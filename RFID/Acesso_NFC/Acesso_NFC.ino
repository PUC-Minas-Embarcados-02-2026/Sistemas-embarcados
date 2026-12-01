#include <SPI.h>
#include <MFRC522.h>
#include "LeitorNfc.h"

// Use 0 para a montagem de teste com LEDs nos GPIOs 25 e 26.
#define USAR_LCD 1

#if USAR_LCD
#include <Wire.h>
#include <LiquidCrystal_I2C.h>
LiquidCrystal_I2C lcd(0x27, 16, 2);
constexpr unsigned long TEMPO_EXIBICAO = 3000;
#else
constexpr int LED_VERDE = 25;
constexpr int LED_VERMELHO = 26;
constexpr unsigned long TEMPO_EXIBICAO = 500;
#endif

constexpr int SS_PIN = 21;
constexpr int RST_PIN = 22;
const byte uidCadastrado[] = {0xB7, 0x9F, 0x14, 0x15};

MFRC522 rfid(SS_PIN, RST_PIN);
LeitorNfc leitorNfc(rfid);

bool validarPasse(const byte (&passe)[LeitorNfc::TAMANHO_PASSE]);

void setup() {
  Serial.begin(115200);
  Serial.setTimeout(100);
  SPI.begin(18, 19, 23, SS_PIN);
  rfid.PCD_Init();

#if USAR_LCD
  Wire.begin(25, 26);
  lcd.init();
  lcd.backlight();
#else
  pinMode(LED_VERDE, OUTPUT);
  pinMode(LED_VERMELHO, OUTPUT);
#endif
  mostrarTelaPadrao();
  Serial.println("Aproxime a tag...");
}

void loop() {
  if (!rfid.PICC_IsNewCardPresent() || !rfid.PICC_ReadCardSerial()) {
    delay(50);
    return;
  }

  const bool usaIsoDep = (rfid.uid.sak & 0x20) != 0;
  bool acessoLiberado;
  if (usaIsoDep) {
    byte passe[LeitorNfc::TAMANHO_PASSE];
    const bool recebeuPasse = leitorNfc.lerPasse(passe);
    // Encerra a sessão mesmo se o telefone saiu antes da resposta.
    rfid.PCD_AntennaOff();
    delay(10);
    rfid.PCD_AntennaOn();
    acessoLiberado = recebeuPasse && validarPasse(passe);
  } else {
    acessoLiberado = rfid.uid.size == sizeof(uidCadastrado) &&
                    memcmp(rfid.uid.uidByte, uidCadastrado, sizeof(uidCadastrado)) == 0;
    rfid.PICC_HaltA();
  }
  rfid.PCD_StopCrypto1();

  Serial.println(acessoLiberado ? "Abre porta" : "Invalido :(");
#if USAR_LCD
  lcd.clear();
  lcd.print(acessoLiberado ? "Bem vindo!" : "Invalido");
#else
  digitalWrite(LED_VERDE, acessoLiberado ? HIGH : LOW);
  digitalWrite(LED_VERMELHO, acessoLiberado ? LOW : HIGH);
#endif
  delay(TEMPO_EXIBICAO);
  mostrarTelaPadrao();
}

bool validarPasse(const byte (&passe)[LeitorNfc::TAMANHO_PASSE]) {
  char codigo[2 * LeitorNfc::TAMANHO_PASSE + 1];
  for (size_t i = 0; i < sizeof(passe); ++i) {
    snprintf(codigo + 2 * i, 3, "%02x", static_cast<unsigned int>(passe[i]));
  }
  Serial.printf("NFC VALIDAR %s\n", codigo);
  const String aceito = String("NFC OK ") + codigo;
  const String negado = String("NFC NEGADO ") + codigo;
  const unsigned long inicio = millis();
  while (millis() - inicio < 8000) {
    if (Serial.available()) {
      String resposta = Serial.readStringUntil('\n');
      resposta.trim();
      if (resposta == aceito) return true;
      if (resposta == negado) return false;
    }
    delay(5);
  }
  Serial.println("NFC: validador serial indisponivel");
  return false;
}

void mostrarTelaPadrao() {
#if USAR_LCD
  lcd.clear();
  lcd.setCursor(0, 0);
  lcd.print("Aproxime o");
  lcd.setCursor(0, 1);
  lcd.print("cartao/rosto");
#else
  digitalWrite(LED_VERDE, LOW);
  digitalWrite(LED_VERMELHO, LOW);
#endif
}
