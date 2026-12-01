#include "LeitorNfc.h"

namespace {
constexpr byte selecionar[] = {0x00, 0xA4, 0x04, 0x00, 0x08,
                              0xF0, 0x50, 0x55, 0x43, 0x41, 0x43, 0x43, 0x02, 0x00};
constexpr byte ler[] = {0x80, 0x10, 0x00, 0x00, LeitorNfc::TAMANHO_PASSE};
constexpr byte tamanhoFila = 64;
constexpr unsigned long esperaQuadroMs = 250;
}

bool LeitorNfc::lerPasse(byte (&passe)[TAMANHO_PASSE]) {
  // RATS com quadro de recepção limitado a 64 bytes e CID 0.
  byte rats[] = {0xE0, 0x50, 0, 0};
  byte ats[tamanhoFila];
  byte tamanhoAts = sizeof(ats);
  if (!trocarQuadro(rats, 2, ats, tamanhoAts) ||
      tamanhoAts == 0 || ats[0] != tamanhoAts) return false;
  if (tamanhoAts >= 2) {
    // O quadro de seleção da aplicação ocupa 17 bytes.
    const byte formato = ats[1];
    const byte fsci = formato & 0x0F;
    if (fsci < 1 || fsci > 8) return false;
    if (formato & 0x20) {
      const byte posicaoTb = 2 + ((formato & 0x10) != 0);
      if (posicaoTb >= tamanhoAts) return false;
      const byte sfgi = ats[posicaoTb] & 0x0F;
      if (sfgi > 8) return false;
      // SFGT = (4096 / 13,56 MHz) * 2^SFGI, em ms arredondados.
      delay(((303UL << sfgi) + 999) / 1000);
    }
  }

  byte resposta[tamanhoFila];
  byte tamanhoResposta = sizeof(resposta);
  if (!trocarApdu(0x02, selecionar, sizeof(selecionar), resposta, tamanhoResposta) ||
      tamanhoResposta != 2 || resposta[0] != 0x90 || resposta[1] != 0) return false;

  tamanhoResposta = sizeof(resposta);
  if (!trocarApdu(0x03, ler, sizeof(ler), resposta, tamanhoResposta) ||
      tamanhoResposta != sizeof(passe) + 2 ||
      resposta[sizeof(passe)] != 0x90 || resposta[sizeof(passe) + 1] != 0) return false;

  memcpy(passe, resposta, sizeof(passe));
  return true;
}

bool LeitorNfc::trocarApdu(byte bloco, const byte* apdu, byte tamanho,
                           byte* resposta, byte& tamanhoResposta) {
  byte envio[tamanhoFila];
  envio[0] = bloco;
  memcpy(envio + 1, apdu, tamanho);
  byte entrada[tamanhoFila];
  byte tamanhoEntrada = sizeof(entrada);
  if (!trocarQuadro(envio, tamanho + 1, entrada, tamanhoEntrada)) return false;

  // O controlador NFC pode pedir mais tempo para a resposta do app.
  for (byte tentativas = 0; tamanhoEntrada == 2 && entrada[0] == 0xF2 && tentativas < 4; ++tentativas) {
    const byte multiplicador = entrada[1] & 0x3F;
    if (multiplicador == 0 || multiplicador > 59) return false;
    envio[0] = 0xF2;
    envio[1] = multiplicador;
    tamanhoEntrada = sizeof(entrada);
    if (!trocarQuadro(envio, 2, entrada, tamanhoEntrada)) return false;
  }

  if (tamanhoEntrada == 0 || entrada[0] != bloco || tamanhoEntrada - 1 > tamanhoResposta) {
    return false;
  }
  tamanhoResposta = tamanhoEntrada - 1;
  memcpy(resposta, entrada + 1, tamanhoResposta);
  return true;
}

bool LeitorNfc::trocarQuadro(byte* envio, byte tamanho, byte* resposta, byte& tamanhoResposta) {
  if (rfid.PCD_CalculateCRC(envio, tamanho, envio + tamanho) != MFRC522::STATUS_OK) return false;

  // 10000 ciclos de 25 us dão ao Android 250 ms por quadro.
  rfid.PCD_WriteRegister(MFRC522::TReloadRegH, 0x27);
  rfid.PCD_WriteRegister(MFRC522::TReloadRegL, 0x10);
  rfid.PCD_WriteRegister(MFRC522::CommandReg, MFRC522::PCD_Idle);
  rfid.PCD_WriteRegister(MFRC522::ComIrqReg, 0x7F);
  rfid.PCD_WriteRegister(MFRC522::FIFOLevelReg, 0x80);
  rfid.PCD_WriteRegister(MFRC522::FIFODataReg, tamanho + 2, envio);
  rfid.PCD_WriteRegister(MFRC522::BitFramingReg, 0);
  rfid.PCD_WriteRegister(MFRC522::CommandReg, MFRC522::PCD_Transceive);
  rfid.PCD_SetRegisterBitMask(MFRC522::BitFramingReg, 0x80);

  const unsigned long inicio = millis();
  byte irq;
  do {
    irq = rfid.PCD_ReadRegister(MFRC522::ComIrqReg);
    if (irq & 0x33) break; // RxIRq, IdleIRq, ErrIRq ou TimerIRq
    yield();
  } while (millis() - inicio < esperaQuadroMs);
  rfid.PCD_WriteRegister(MFRC522::CommandReg, MFRC522::PCD_Idle);
  rfid.PCD_WriteRegister(MFRC522::TReloadRegH, 0x03);
  rfid.PCD_WriteRegister(MFRC522::TReloadRegL, 0xE8);

  const byte recebidos = rfid.PCD_ReadRegister(MFRC522::FIFOLevelReg);
  if ((irq & 0x20) == 0 || (rfid.PCD_ReadRegister(MFRC522::ErrorReg) & 0x1F) != 0 ||
      (rfid.PCD_ReadRegister(MFRC522::ControlReg) & 0x07) != 0 ||
      recebidos < 3 || recebidos > tamanhoResposta) return false;

  rfid.PCD_ReadRegister(MFRC522::FIFODataReg, recebidos, resposta, 0);
  tamanhoResposta = recebidos - 2;
  byte crc[2];
  return rfid.PCD_CalculateCRC(resposta, tamanhoResposta, crc) == MFRC522::STATUS_OK &&
         crc[0] == resposta[tamanhoResposta] && crc[1] == resposta[tamanhoResposta + 1];
}
