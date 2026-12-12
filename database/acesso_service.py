from firebase_config import db
from google.cloud import firestore


def registrar_acesso(usuario_id, nome, metodo, autorizado, dispositivo_id, perfil=None):
    documento = db.collection("acessos").add({
        "usuarioId": usuario_id,
        "nome": nome,
        "perfil": perfil,
        "metodo": metodo,
        "autorizado": autorizado,
        "dispositivoId": dispositivo_id,
        "dataHora": firestore.SERVER_TIMESTAMP,
    })

    return documento