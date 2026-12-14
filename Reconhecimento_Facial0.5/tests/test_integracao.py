"""Testes sem credenciais, webcam ou dados pessoais."""
import sys
from datetime import datetime, timedelta, timezone
from pathlib import Path
from types import SimpleNamespace

import numpy as np
import pytest
from google.api_core.exceptions import FailedPrecondition
from firebase_admin import firestore

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from facial_real import (
    normalizar,
    identificar,
    matriz_alinhamento,
    validar_rosto,
    DESTINO,
    FotoInvalida,
)
from face_utils import ResultadoRosto
from banco_facial import (
    analisar_documento,
    buscar_por_rfid,
    candidato,
    processar_documento,
    registrar_decisao,
    registrar_decisao_rfid,
)
from hardware_pi import HardwareCatraca, _uid_bytes_para_hex, _limpar_ascii
from catraca_firebase import deve_rodar_sem_janela


def vetor(indice=0):
    resultado = np.zeros(512, dtype=np.float32)
    resultado[indice] = 1
    return resultado


class MotorTeste:
    modelo_id = 'modelo-teste'

    def processar_foto(self, foto):
        if foto != b'foto-valida':
            raise FotoInvalida('Capture outra foto.')
        return SimpleNamespace(vetor=vetor())


def cadastro():
    return {'nome': 'Pessoa de teste', 'consentimento': True,
            'fotoRosto': b'foto-valida', 'fotoVersao': 'v1', 'facialStatus': 'pendente'}


def pronto():
    dados = cadastro()
    dados.update(analisar_documento(dados, MotorTeste()))
    return dados


def landmarks_validos(z_boca_var=True):
    """Cria 478 landmarks sintéticos com variância de z adequada na boca."""
    lms = [SimpleNamespace(x=0.5, y=0.5, z=0.0) for _ in range(478)]
    if z_boca_var:
        # Índices da boca em face_utils: [13, 14, 61, 291, 78, 308]
        for idx, z in zip([13, 14, 61, 291, 78, 308], [-0.02, 0.02, -0.02, 0.02, -0.01, 0.01]):
            lms[idx] = SimpleNamespace(x=0.5, y=0.5, z=z)
    return lms


def rosto_sintetico(**overrides):
    base = dict(
        landmarks=landmarks_validos(),
        bbox=(100, 100, 300, 300),
        proporcao_frame=0.35,
        proporcao_olhos=0.14,
        yaw=0.0,
        pitch=0.0,
        nitidez=100.0,
        bordas_olhos=0.20,
    )
    base.update(overrides)
    return ResultadoRosto(**base)


def test_modelo_aceita_mesma_pessoa_e_rejeita_desconhecido():
    pessoa = {'id': 'a', 'vetor': vetor()}
    assert identificar(vetor(), [pessoa])[0] is pessoa
    assert identificar(vetor(1), [pessoa])[0] is None


def test_ambiguo_nao_libera():
    pessoas = [{'id': 'a', 'vetor': vetor()}, {'id': 'b', 'vetor': vetor()}]
    assert identificar(vetor(), pessoas)[0] is None


@pytest.mark.parametrize('entrada', [np.zeros(512), np.ones(128), np.full(512, np.nan), np.full(512, np.inf)])
def test_vetor_invalido_rejeitado(entrada):
    with pytest.raises(ValueError):
        normalizar(entrada)


def test_alinhamento_recupera_rotacao_escala_e_deslocamento():
    angulo = 0.2
    rotacao = np.array([[np.cos(angulo), -np.sin(angulo)], [np.sin(angulo), np.cos(angulo)]])
    origem = 2.3 * DESTINO @ rotacao.T + [80, 20]
    matriz = matriz_alinhamento(origem)
    resultado = np.c_[origem, np.ones(5)] @ matriz.T
    np.testing.assert_allclose(resultado, DESTINO, atol=1e-4)


def test_cadastro_valido_vira_candidato():
    dados = pronto()
    assert dados['facialStatus'] == 'pronto'
    assert dados['cadastroConcluido'] is True
    assert candidato('id-1', dados, MotorTeste.modelo_id)['id'] == 'id-1'
    assert analisar_documento(dados, MotorTeste()) is None  # sem loop do listener


def test_foto_ruim_limpa_vetor_anterior():
    dados = pronto()
    dados.update(fotoRosto=b'ruim', fotoVersao='v2', facialStatus='pendente')
    resultado = analisar_documento(dados, MotorTeste())
    assert resultado['facialStatus'] == 'erro'
    assert resultado['facialEmbedding'] is firestore.DELETE_FIELD
    assert resultado['cadastroConcluido'] is False
    dados.update(resultado)
    assert analisar_documento(dados, MotorTeste()) is None


@pytest.mark.parametrize('mudanca', [
    {'consentimento': False}, {'cadastroConcluido': False},
    {'facialStatus': 'pendente'}, {'fotoVersao': 'v2'}, {'fotoRosto': b'outra'},
    {'facialModelo': 'outro'}, {'facialEmbedding': [0] * 128},
])
def test_galeria_nao_aceita_dados_revogados_ou_desatualizados(mudanca):
    dados = pronto()
    dados.update(mudanca)
    assert candidato('id-1', dados, MotorTeste.modelo_id) is None


def test_sem_consentimento_nao_processa():
    dados = cadastro()
    dados['consentimento'] = False
    assert analisar_documento(dados, MotorTeste()) is None


def test_cadastros_antigos_sem_versao_podem_ser_processados():
    dados = cadastro()
    del dados['fotoVersao']
    dados.update(analisar_documento(dados, MotorTeste()))
    assert candidato('antigo', dados, MotorTeste.modelo_id) is not None


def test_foto_alterada_durante_inferencia_nao_sobrescreve():
    class Referencia:
        def update(self, resultado, option):
            assert option == 'versao-original'
            raise FailedPrecondition('Documento foi alterado')
    documento = SimpleNamespace(exists=True, id='id', update_time='versao-original',
                               reference=Referencia(), to_dict=cadastro)
    db = SimpleNamespace(write_option=lambda last_update_time: last_update_time)
    assert processar_documento(db, documento, MotorTeste()) is False


@pytest.mark.parametrize('revogado', [False, True])
def test_decisao_revalida_consentimento_antes_de_registrar(monkeypatch, revogado):
    dados = pronto()
    pessoa = candidato('id-1', dados, MotorTeste.modelo_id)
    if revogado:
        dados['consentimento'] = False
    gravacoes = []
    monkeypatch.setattr(firestore, 'transactional', lambda funcao: funcao)
    documento = SimpleNamespace(id='id-1', exists=True, to_dict=lambda: dados)
    referencia = SimpleNamespace(get=lambda transaction: documento)
    colecao = SimpleNamespace(document=lambda *args: referencia)
    transacao = SimpleNamespace(set=lambda referencia, dados: gravacoes.append(dados))
    db = SimpleNamespace(collection=lambda nome: colecao, transaction=lambda: transacao)
    autorizado = registrar_decisao(db, pessoa, 0.9, MotorTeste.modelo_id, 'teste')
    assert autorizado is not revogado
    assert gravacoes[0]['autorizado'] is not revogado
    assert gravacoes[0]['acionamentoFisico'] is False
    assert gravacoes[0]['usuarioId'] == (None if revogado else 'id-1')


# ---------- Visitantes cadastrados por funcionários ----------

def visitante_facial(**mudanca):
    dados = cadastro()
    dados.update(metodo='facial', ativo=True,
                 validoAte=datetime.now(timezone.utc) + timedelta(hours=2))
    dados.update(analisar_documento(dados, MotorTeste()))
    dados.update(mudanca)
    return dados


def test_visitante_com_foto_validada_e_acesso_vigente_vira_candidato():
    pessoa = candidato('v-1', visitante_facial(), MotorTeste.modelo_id, 'visitantes')
    assert pessoa['id'] == 'v-1'
    assert pessoa['colecao'] == 'visitantes'
    assert pessoa['perfil'] == 'visitante'
    assert pessoa['expira'] is not None


@pytest.mark.parametrize('mudanca', [
    {'ativo': False},                                                   # revogado
    {'validoAte': datetime.now(timezone.utc) - timedelta(minutes=1)},   # expirado
    {'validoAte': datetime.now()},                                      # sem fuso horário
    {'validoAte': None},
    {'metodo': 'cartao'},                                               # entra só pelo cartão
    {'cadastroConcluido': False}, {'facialStatus': 'erro'},
])
def test_visitante_fora_da_regra_nao_entra_na_galeria(mudanca):
    assert candidato('v-1', visitante_facial(**mudanca), MotorTeste.modelo_id, 'visitantes') is None


def test_visitante_processa_foto_como_um_cadastro_comum():
    dados = cadastro()
    dados.update(metodo='facial', ativo=True,
                 validoAte=datetime.now(timezone.utc) + timedelta(hours=2))
    resultado = analisar_documento(dados, MotorTeste())
    assert resultado['facialStatus'] == 'pronto'
    assert resultado['cadastroConcluido'] is True


def test_decisao_do_visitante_revalida_validade_e_registra_perfil(monkeypatch):
    dados = visitante_facial()
    pessoa = candidato('v-1', dados, MotorTeste.modelo_id, 'visitantes')
    colecoes = []
    gravacoes = []
    monkeypatch.setattr(firestore, 'transactional', lambda funcao: funcao)

    def colecao(nome):
        colecoes.append(nome)
        documento = SimpleNamespace(id='v-1', exists=True, to_dict=lambda: dados)
        return SimpleNamespace(document=lambda *args: SimpleNamespace(get=lambda transaction: documento))

    transacao = SimpleNamespace(set=lambda referencia, dados: gravacoes.append(dados))
    db = SimpleNamespace(collection=lambda nome: colecao(nome) if nome != 'acessos'
                         else SimpleNamespace(document=lambda *args: None),
                         transaction=lambda: transacao)
    assert registrar_decisao(db, pessoa, 0.9, MotorTeste.modelo_id, 'teste') is True
    assert colecoes[0] == 'visitantes'
    assert gravacoes[0]['perfil'] == 'visitante'

    # O acesso expira depois de o rosto entrar na galeria: a decisão revalida.
    dados['validoAte'] = datetime.now(timezone.utc) - timedelta(seconds=1)
    assert registrar_decisao(db, pessoa, 0.9, MotorTeste.modelo_id, 'teste') is False
    assert gravacoes[1]['autorizado'] is False
    assert gravacoes[1]['usuarioId'] is None


# ---------- Filtros de qualidade da v0.5 integrados ao motor ONNX ----------

def test_validar_rosto_aceita_rosto_frontal_nitido_sem_acessorios():
    validar_rosto(rosto_sintetico(), modo='registro', verificar_acessorios=True)
    validar_rosto(rosto_sintetico(), modo='destravamento', verificar_acessorios=False)


@pytest.mark.parametrize('campo,valor,trecho', [
    ('proporcao_olhos', 0.05, 'Aproxime-se'),
    ('proporcao_olhos', 0.30, 'Afaste-se'),
    ('yaw', 0.25, 'frente'),
    ('pitch', 0.30, 'reta'),
    ('nitidez', 10.0, 'borrada'),
])
def test_validar_rosto_rejeita_distancia_pose_e_nitidez(campo, valor, trecho):
    with pytest.raises(FotoInvalida, match=trecho):
        validar_rosto(rosto_sintetico(**{campo: valor}), modo='registro', verificar_acessorios=True)


def test_validar_rosto_checa_acessorios_apenas_quando_habilitado():
    com_oculos = rosto_sintetico(bordas_olhos=0.55)
    with pytest.raises(FotoInvalida, match='óculos'):
        validar_rosto(com_oculos, modo='registro', verificar_acessorios=True)
    # No destravamento, acessórios não bloqueiam
    validar_rosto(com_oculos, modo='destravamento', verificar_acessorios=False)

    com_mascara = rosto_sintetico(landmarks=landmarks_validos(z_boca_var=False))
    with pytest.raises(FotoInvalida, match='máscara'):
        validar_rosto(com_mascara, modo='registro', verificar_acessorios=True)
    validar_rosto(com_mascara, modo='destravamento', verificar_acessorios=False)


# ---------- Hardware direto na Raspberry Pi 5 e RFID no Firestore ----------

def test_hardware_catraca_modo_simulado_e_formatacao():
    assert _uid_bytes_para_hex([0xB7, 0x9F, 0x14, 0x15, 0x29]) == 'B79F1415'
    assert _limpar_ascii('João da Silva Pereira', 16) == 'Joao da Silva Pe'

    hw = HardwareCatraca(simular=True)
    assert hw.acionamento_fisico is False
    assert hw.ler_rfid() is None
    assert 'Servo:SIM' in hw.status_resumo()
    hw.liberar_acesso('João', via='facial')
    hw.negar_acesso('Cartao invalido')
    hw.fechar()


def test_rfid_busca_usuario_visitante_e_registra_decisao():
    agora = datetime.now(timezone.utc)
    usuarios_docs = [
        SimpleNamespace(id='u-1', to_dict=lambda: {'nome': 'Maria', 'perfil': 'aluno', 'rfid': 'B79F1415'}),
    ]
    visitantes_docs = [
        SimpleNamespace(id='v-ok', to_dict=lambda: {
            'nome': 'Carlos', 'metodo': 'cartao', 'ativo': True,
            'cartaoUid': 'AABBCCDD', 'validoAte': agora + timedelta(hours=1),
        }),
        SimpleNamespace(id='v-exp', to_dict=lambda: {
            'nome': 'Expirado', 'metodo': 'cartao', 'ativo': True,
            'cartaoUid': '11223344', 'validoAte': agora - timedelta(minutes=5),
        }),
    ]
    acessos = []

    class QueryFake:
        def __init__(self, docs, campo, valor):
            self._docs = [d for d in docs if (d.to_dict() or {}).get(campo) == valor]
        def limit(self, n):
            self._docs = self._docs[:n]
            return self
        def stream(self):
            return iter(self._docs)

    class ColecaoFake:
        def __init__(self, nome):
            self._nome = nome
        def where(self, campo, op, valor):
            docs = usuarios_docs if self._nome == 'usuarios' else visitantes_docs
            return QueryFake(docs, campo, valor)
        def document(self):
            return SimpleNamespace(set=lambda dados: acessos.append(dados))

    db = SimpleNamespace(collection=lambda nome: ColecaoFake(nome))

    ok_u, p_u = registrar_decisao_rfid(db, 'b7 9f 14 15', 'raspberry_pi_5', acionamento_fisico=True, agora=agora)
    assert ok_u is True and p_u['id'] == 'u-1'
    assert acessos[-1]['metodo'] == 'rfid' and acessos[-1]['acionamentoFisico'] is True

    ok_v, p_v = registrar_decisao_rfid(db, 'AABBCCDD', 'raspberry_pi_5', acionamento_fisico=True, agora=agora)
    assert ok_v is True and p_v['perfil'] == 'visitante'

    ok_exp, p_exp = registrar_decisao_rfid(db, '11223344', 'raspberry_pi_5', agora=agora)
    assert ok_exp is False and p_exp is None
    assert buscar_por_rfid(db, 'FFFFFFFF', agora=agora) is None


def test_modo_headless_automatico_sem_display(monkeypatch):
    assert deve_rodar_sem_janela(True, False) is True
    assert deve_rodar_sem_janela(False, True) is False
    monkeypatch.setattr('catraca_firebase.os.name', 'posix')
    monkeypatch.delenv('DISPLAY', raising=False)
    monkeypatch.delenv('WAYLAND_DISPLAY', raising=False)
    assert deve_rodar_sem_janela(False, False) is True
    monkeypatch.setenv('DISPLAY', ':0')
    assert deve_rodar_sem_janela(False, False) is False
