#pragma once

#include <MFRC522.h>

class LeitorNfc {
public:
  static constexpr size_t TAMANHO_PASSE = 16;

  explicit LeitorNfc(MFRC522& leitor) : rfid(leitor) {}
  bool lerPasse(byte (&passe)[TAMANHO_PASSE]);

private:
  MFRC522& rfid;
  bool trocarQuadro(byte* envio, byte tamanho, byte* resposta, byte& tamanhoResposta);
  bool trocarApdu(byte bloco, const byte* apdu, byte tamanho, byte* resposta, byte& tamanhoResposta);
};
