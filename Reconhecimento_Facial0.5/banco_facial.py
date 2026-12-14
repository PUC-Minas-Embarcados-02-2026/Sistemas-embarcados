"""Contrato Firebase comum ao processador de cadastro e à catraca."""
from datetime import datetime, timedelta, timezone
from hashlib import sha256
from pathlib import Path
import os
import re

import firebase_admin
from firebase_admin import credentials, firestore
from google.api_core.exceptions import FailedPrecondition, NotFound

from facial_real import FotoInvalida, normalizar


def conectar():
    caminho = Path(os.environ.get('GOOGLE_APPLICATION_CREDENTIALS') or
                   Path(__file__).resolve().parents[1] / 'database' / 'firebase_credentials.json')
    if not caminho.is_file():
        raise FileNotFoundError(
            'Credencial Firebase Admin ausente. Configure GOOGLE_APPLICATION_CREDENTIALS '
            'ou coloque o arquivo em database/firebase_credentials.json. Não envie a chave ao GitHub.')
    try:
        app = firebase_admin.get_app('facial')
    except ValueError:
        app = firebase_admin.initialize_app(credentials.Certificate(str(caminho)), name='facial')
    print(f'Projeto Firebase: {app.project_id}')
    return firestore.client(app=app)


def assinatura_foto(dados):
    foto = dados.get('fotoRosto')
    return sha256(foto).hexdigest() if isinstance(foto, bytes) else ''


def versao_foto(dados):
    # Compatível com fotos já cadastradas antes desta integração.
    return dados.get('fotoVersao') or assinatura_foto(dados)


def analisar_documento(dados, motor):
    if dados.get('consentimento') is not True:
        return None
    assinatura = assinatura_foto(dados)
    versao = versao_foto(dados)
    if (dados.get('facialFotoHash') == assinatura and
            dados.get('facialResultadoVersao') == versao and
            dados.get('facialModelo') == motor.modelo_id and
            dados.get('facialStatus') in ('pronto', 'erro')):
        return None
    resultado = {
        'facialModelo': motor.modelo_id,
        'facialFotoHash': assinatura,
        'facialResultadoVersao': versao,
        'facialProcessadoEm': firestore.SERVER_TIMESTAMP,
    }
    try:
        rosto = motor.processar_foto(dados.get('fotoRosto'))
        resultado.update(facialStatus='pronto', facialMensagem='Rosto pronto para reconhecimento.',
                         facialEmbedding=normalizar(rosto.vetor).tolist(), cadastroConcluido=True)
    except FotoInvalida as erro:
        resultado.update(facialStatus='erro', facialMensagem=str(erro),
                         facialEmbedding=firestore.DELETE_FIELD, cadastroConcluido=False)
    return resultado


def processar_documento(db, documento, motor):
    if not documento.exists:
        return False
    resultado = analisar_documento(documento.to_dict(), motor)
    if resultado is None:
        return False
    try:
        # Se houve nova foto, edição ou exclusão durante a inferência, o resultado
        # antigo não pode sobrescrever o cadastro mais recente.
        documento.reference.update(resultado, option=db.write_option(
            last_update_time=documento.update_time))
    except (FailedPrecondition, NotFound):
        return False
    print(f"Cadastro {documento.id}: {resultado['facialStatus']}")
    return True


def visitante_vigente(dados, agora=None):
    """Visitante com acesso ativo (não revogado) e dentro da validade."""
    valido_ate = dados.get('validoAte')
    agora = agora or datetime.now(timezone.utc)
    return (dados.get('ativo') is True and isinstance(valido_ate, datetime) and
            valido_ate.tzinfo is not None and valido_ate > agora)


def candidato(documento_id, dados, modelo_id, colecao='usuarios'):
    # Visitantes (cadastrados por funcionários) entram pelo rosto só enquanto
    # o acesso estiver ativo e dentro da validade.
    if colecao == 'visitantes' and not (dados.get('metodo') == 'facial' and
                                        visitante_vigente(dados)):
        return None
    if not (dados.get('consentimento') is True and
            dados.get('cadastroConcluido') is True and
            dados.get('facialStatus') == 'pronto' and
            dados.get('facialModelo') == modelo_id and
            dados.get('facialResultadoVersao') == versao_foto(dados) and
            dados.get('facialFotoHash') == assinatura_foto(dados)):
        return None
    try:
        vetor = normalizar(dados.get('facialEmbedding'))
    except (ValueError, TypeError):
        return None
    return {'id': documento_id, 'colecao': colecao, 'nome': dados.get('nome', 'Usuário'),
            'perfil': 'visitante' if colecao == 'visitantes' else dados.get('perfil'),
            'expira': dados.get('validoAte') if colecao == 'visitantes' else None,
            'vetor': vetor, 'versao': versao_foto(dados), 'hash': assinatura_foto(dados)}


def registrar_decisao(db, usuario, nota, modelo_id, dispositivo_id,
                      acionamento_fisico=False):
    """Revalida cadastro antes de liberar, registra sem armazenar foto da webcam."""
    @firestore.transactional
    def gravar(transacao):
        autorizado = False
        atual = None
        if usuario:
            colecao = usuario.get('colecao', 'usuarios')
            doc = db.collection(colecao).document(usuario['id']).get(transaction=transacao)
            atual = candidato(doc.id, doc.to_dict() or {}, modelo_id, colecao) if doc.exists else None
            autorizado = bool(atual and atual['versao'] == usuario['versao'] and
                              atual['hash'] == usuario['hash'])
        transacao.set(db.collection('acessos').document(), {
            'usuarioId': atual['id'] if autorizado else None,
            'nome': atual['nome'] if autorizado else None,
            'perfil': atual['perfil'] if autorizado else None,
            'metodo': 'facial', 'autorizado': autorizado,
            'similaridade': float(nota), 'modelo': modelo_id,
            'dispositivoId': dispositivo_id, 'dataHora': firestore.SERVER_TIMESTAMP,
            'modo': 'producao' if acionamento_fisico else 'demonstracao',
            'acionamentoFisico': bool(acionamento_fisico),
        })
        return autorizado
    return gravar(db.transaction())


def buscar_por_rfid(db, uid, agora=None):
    """Busca usuário (usuarios.rfid) ou visitante vigente (visitantes.cartaoUid) pelo UID."""
    uid_limpo = str(uid).replace(' ', '').upper()
    if not uid_limpo:
        return None
    for doc in db.collection('usuarios').where('rfid', '==', uid_limpo).limit(1).stream():
        dados = doc.to_dict() or {}
        return {
            'id': doc.id,
            'colecao': 'usuarios',
            'nome': dados.get('nome', 'Usuário'),
            'perfil': dados.get('perfil'),
        }
    for doc in db.collection('visitantes').where('cartaoUid', '==', uid_limpo).stream():
        dados = doc.to_dict() or {}
        if dados.get('metodo') == 'cartao' and visitante_vigente(dados, agora=agora):
            return {
                'id': doc.id,
                'colecao': 'visitantes',
                'nome': dados.get('nome', 'Visitante'),
                'perfil': 'visitante',
            }
    return None


def registrar_decisao_rfid(db, uid, dispositivo_id, acionamento_fisico=False, agora=None):
    """Valida o UID no Firestore e registra a tentativa de acesso por RFID em 'acessos'."""
    uid_limpo = str(uid).replace(' ', '').upper()
    pessoa = buscar_por_rfid(db, uid_limpo, agora=agora)
    autorizado = pessoa is not None
    db.collection('acessos').document().set({
        'usuarioId': pessoa['id'] if autorizado else None,
        'nome': pessoa['nome'] if autorizado else None,
        'perfil': pessoa['perfil'] if autorizado else None,
        'metodo': 'rfid', 'cartaoUid': uid_limpo, 'autorizado': autorizado,
        'dispositivoId': dispositivo_id, 'dataHora': firestore.SERVER_TIMESTAMP,
        'modo': 'producao' if acionamento_fisico else 'demonstracao',
        'acionamentoFisico': bool(acionamento_fisico),
    })
    return autorizado, pessoa


def registrar_decisao_nfc(db, passe, dispositivo_id, acionamento_fisico=False, agora=None):
    """Valida e consome passe temporário em 'passesNfc' (NFC HCE) e registra em 'acessos'."""
    codigo = str(passe or '').strip().lower()
    formato_valido = bool(re.fullmatch(r'[0-9a-f]{32}', codigo))

    @firestore.transactional
    def gravar(transacao):
        autorizado = False
        pessoa = None

        if formato_valido:
            resultados = list(
                db.collection('passesNfc')
                .where('passe', '==', codigo)
                .limit(2)
                .get(transaction=transacao)
            )
            if len(resultados) == 1:
                doc_passe = resultados[0]
                dados_passe = doc_passe.to_dict() or {}
                emitido_em = dados_passe.get('emitidoEm')
                referencia_tempo = getattr(doc_passe, 'read_time', None) or agora or datetime.now(timezone.utc)
                if (
                    isinstance(emitido_em, datetime)
                    and emitido_em.tzinfo is not None
                    and timedelta(0) <= (referencia_tempo - emitido_em) < timedelta(seconds=30)
                ):
                    doc_usuario = db.collection('usuarios').document(doc_passe.id).get(transaction=transacao)
                    usuario = doc_usuario.to_dict() or {} if getattr(doc_usuario, 'exists', True) else {}
                    if (
                        usuario.get('nfcAutorizado') is True
                        and usuario.get('cadastroConcluido') is True
                        and usuario.get('facialStatus') == 'pronto'
                    ):
                        transacao.delete(doc_passe.reference)
                        autorizado = True
                        pessoa = {
                            'id': doc_passe.id,
                            'colecao': 'usuarios',
                            'nome': usuario.get('nome', 'Usuário'),
                            'perfil': usuario.get('perfil'),
                        }

        transacao.set(db.collection('acessos').document(), {
            'usuarioId': pessoa['id'] if autorizado else None,
            'nome': pessoa['nome'] if autorizado else None,
            'perfil': pessoa['perfil'] if autorizado else None,
            'metodo': 'nfc', 'autorizado': autorizado,
            'dispositivoId': dispositivo_id, 'dataHora': firestore.SERVER_TIMESTAMP,
            'modo': 'producao' if acionamento_fisico else 'demonstracao',
            'acionamentoFisico': bool(acionamento_fisico),
        })
        return autorizado, pessoa

    return gravar(db.transaction())
