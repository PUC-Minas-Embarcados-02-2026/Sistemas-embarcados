from datetime import datetime, timezone

from google.api_core.gapic_v1.method import DEFAULT

from firebase_config import db


def visitante_valido(dados, agora=None):
    """Cartão de visitante: acesso ativo (não revogado) e dentro da validade."""
    valido_ate = dados.get("validoAte")
    agora = agora or datetime.now(timezone.utc)
    return (
        dados.get("metodo") == "cartao"
        and dados.get("ativo") is True
        and isinstance(valido_ate, datetime)
        and valido_ate.tzinfo is not None
        and valido_ate > agora
    )


def buscar_visitante_por_cartao(uid, *, timeout=None, retry=DEFAULT):
    # Um mesmo cartão pode ter sido emprestado a vários visitantes ao longo
    # dos dias: vale o cadastro que ainda está ativo e dentro da validade.
    resultado = db.collection("visitantes").where("cartaoUid", "==", uid).stream(timeout=timeout, retry=retry)

    for documento in resultado:
        visitante = documento.to_dict()
        if visitante_valido(visitante):
            visitante["id"] = documento.id
            visitante["perfil"] = "visitante"
            return visitante

    return None


def buscar_usuario_por_rfid(uid, *, timeout=None, retry=DEFAULT):
    # Padroniza o UID
    uid = uid.replace(" ", "").upper()

    resultado = (
        db.collection("usuarios")
        .where("rfid", "==", uid)
        .limit(1)
        .stream(timeout=timeout, retry=retry)
    )

    for documento in resultado:
        usuario = documento.to_dict()
        usuario["id"] = documento.id
        return usuario

    # Não é de nenhuma pessoa cadastrada: pode ser cartão de visitante.
    return buscar_visitante_por_cartao(uid, timeout=timeout, retry=retry)
