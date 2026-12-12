"""Testes do cartão de visitante, sem credenciais nem Firebase.

Execute dentro da pasta database:  python -m pytest teste_visitante_cartao.py
"""
import sys
from datetime import datetime, timedelta, timezone
from types import SimpleNamespace

import pytest

# rfid_service inicializa o Firebase ao ser importado; aqui usamos um banco falso.
banco_falso = SimpleNamespace(documentos={})
sys.modules["firebase_config"] = SimpleNamespace(db=banco_falso)

import rfid_service  # noqa: E402


def visitante(**mudanca):
    dados = {
        "nome": "Visitante", "metodo": "cartao", "ativo": True,
        "cartaoUid": "B79F1415",
        "validoAte": datetime.now(timezone.utc) + timedelta(hours=2),
    }
    dados.update(mudanca)
    return dados


def test_cartao_vigente_e_valido():
    assert rfid_service.visitante_valido(visitante()) is True


@pytest.mark.parametrize("mudanca", [
    {"ativo": False},
    {"validoAte": datetime.now(timezone.utc) - timedelta(seconds=1)},
    {"validoAte": datetime.now()},
    {"validoAte": None},
    {"metodo": "facial"},
])
def test_cartao_revogado_expirado_ou_de_outro_metodo_nao_entra(mudanca):
    assert rfid_service.visitante_valido(visitante(**mudanca)) is False


class ColecaoFalsa:
    def __init__(self, documentos):
        self.documentos = documentos

    def where(self, campo, operador, valor):
        achados = [d for d in self.documentos if d[1].get(campo) == valor]
        consulta = SimpleNamespace(stream=lambda: [
            SimpleNamespace(id=i, to_dict=lambda dados=dados: dict(dados)) for i, dados in achados])
        consulta.limit = lambda quantidade: consulta
        return consulta


def usar_colecoes(monkeypatch, usuarios=(), visitantes=()):
    colecoes = {"usuarios": ColecaoFalsa(list(usuarios)), "visitantes": ColecaoFalsa(list(visitantes))}
    monkeypatch.setattr(rfid_service, "db", SimpleNamespace(collection=lambda nome: colecoes[nome]))


def test_cartao_emprestado_usa_o_cadastro_que_ainda_vale(monkeypatch):
    usar_colecoes(monkeypatch, visitantes=[
        ("antigo", visitante(nome="Ontem", validoAte=datetime.now(timezone.utc) - timedelta(days=1))),
        ("revogado", visitante(nome="Revogado", ativo=False)),
        ("atual", visitante(nome="Hoje")),
    ])
    achado = rfid_service.buscar_usuario_por_rfid("b7 9f 14 15")
    assert achado["id"] == "atual"
    assert achado["nome"] == "Hoje"
    assert achado["perfil"] == "visitante"


def test_cartao_de_pessoa_cadastrada_tem_prioridade(monkeypatch):
    usar_colecoes(
        monkeypatch,
        usuarios=[("u1", {"nome": "Aluna", "rfid": "B79F1415", "perfil": "aluno"})],
        visitantes=[("v1", visitante())],
    )
    assert rfid_service.buscar_usuario_por_rfid("B79F1415")["id"] == "u1"


def test_cartao_sem_cadastro_vigente_nao_libera(monkeypatch):
    usar_colecoes(monkeypatch, visitantes=[("v1", visitante(ativo=False))])
    assert rfid_service.buscar_usuario_por_rfid("B79F1415") is None
