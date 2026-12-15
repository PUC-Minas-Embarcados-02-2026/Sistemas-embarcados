# PUC Access

O PUC Access é um protótipo de controle de acesso ao campus desenvolvido na disciplina de **Sistemas Embarcados da PUC Minas**. Pelo aplicativo, a pessoa cria sua carteira digital e cadastra uma foto. No totem, ela pode se identificar pelo rosto, por cartão RFID ou aproximando um celular Android com NFC. O visor informa o resultado da tentativa.

| Totem em funcionamento | Montagem interna |
|:---:|:---:|
| <img src="docs/midia/totem-frente.webp" width="310" alt="Frente do totem azul com câmera iluminada e visor aguardando cartão ou rosto"> | <img src="docs/midia/totem-interno.webp" width="310" alt="Gabinete aberto mostrando a Raspberry Pi, o leitor RFID e as conexões do visor"> |
| O LCD orienta quem chega ao terminal. | A Raspberry Pi 5 conecta a câmera, o visor e o leitor de aproximação. |

## Do cadastro à entrada

1. **Criar a carteira.** No aplicativo Flutter, a pessoa cria uma conta com e-mail e senha, informa seus dados e escolhe o perfil de aluno, professor ou funcionário. A conta pertence ao protótipo. O vínculo com a universidade é autodeclarado.
2. **Cadastrar o rosto.** A tela de captura orienta a alinhar os olhos e centralizar o rosto. O app envia a foto ao Firestore. Um serviço Python verifica enquadramento, pose e nitidez e, se aprovada, transforma a imagem em um vetor de 512 valores que representa o rosto.
3. **Apresentar uma credencial.** A Raspberry Pi acompanha a webcam e o leitor de aproximação em paralelo. No acesso facial, o terminal usa o mesmo modelo do cadastro para comparar o rosto observado com os cadastros aprovados. No acesso por cartão, consulta o identificador do cartão. No Android com NFC habilitado no app, valida um passe temporário da carteira digital.
4. **Receber o resultado.** O LCD exibe a resposta e o sistema registra o evento na coleção `acessos`. O código da Raspberry Pi também prevê o acionamento de um servomotor para representar o destravamento. Nos vídeos, a confirmação de acesso aparece no visor.

### Acesso de visitantes

Funcionários com cadastro ativo podem emitir e revogar acessos temporários pelo aplicativo. Para um cartão físico, o funcionário informa o código ou lê o cartão com um Android compatível. Para acesso facial, registra o consentimento do visitante e captura a foto. O acesso por rosto fica disponível após a aprovação da imagem. Na entrada, o sistema verifica se a autorização continua ativa e dentro da validade.

## Demonstrações

| Vídeo | O que observar |
|---|---|
| [Cadastro no aplicativo](docs/midia/cadastro.mp4) | Criação da conta e orientação para tirar a foto de acesso. |
| [Carteira e cadastro de visitantes](docs/midia/visitantes.mp4) | Opções disponíveis ao funcionário e telas de cadastro por cartão ou rosto. |
| [Reconhecimento facial no totem](docs/midia/facial.mp4) | A pessoa se posiciona diante da câmera e o LCD exibe a mensagem de boas-vindas. |
| [Entrada com o celular](docs/midia/celular.mp4) | A carteira digital é aproximada do leitor e o resultado aparece no LCD. |
| [Visão externa e interna do protótipo](docs/midia/montagem.mp4) | O vídeo percorre a frente, a lateral e os componentes dentro do gabinete. |

## Como o sistema se conecta

| Componente | Função |
|---|---|
| Aplicativo Flutter | Autentica a conta pelo Firebase Authentication, captura a foto, apresenta a carteira digital e gerencia visitantes. No Android compatível, usa HCE para apresentar o passe NFC ao leitor. |
| Cloud Firestore | Compartilha os cadastros, o resultado da validação facial e os passes NFC entre o aplicativo e o terminal. Armazena os eventos de acesso. |
| Serviço de cadastro facial | O script `integracao_firebase.py` processa as fotos pendentes. Usa MediaPipe para localizar pontos do rosto e InsightFace com ONNX Runtime para gerar o vetor facial. |
| Terminal embarcado | O script `catraca_firebase.py` recebe imagens da webcam e leituras do MFRC522 por SPI. A Raspberry Pi 5 controla o LCD 16×2 por I²C e executa a lógica de liberação. |

## Como executar

Clone o repositório. Os comandos de cada bloco abaixo partem da raiz da cópia local.

```bash
git clone https://github.com/PUC-Minas-Embarcados-02-2026/Sistemas-embarcados.git
cd Sistemas-embarcados
```

**1. Configurar o Firebase.** Use o mesmo projeto no app e nos serviços Python. Habilite a autenticação por e-mail e senha e configure o Cloud Firestore com as regras de [firestore.rules](firestore.rules). Nos serviços Python, indique a credencial do Firebase Admin por `GOOGLE_APPLICATION_CREDENTIALS` ou mantenha a chave local em `database/firebase_credentials.json`. A chave privada deve ficar fora do Git e do aplicativo.

**2. Iniciar o aplicativo.** Com o Flutter instalado e um Android conectado, execute o bloco abaixo. Para testar a aproximação no totem, use um aparelho físico com NFC e suporte a HCE.

```bash
cd app-mobile
flutter pub get
flutter run
```

**3. Preparar a Raspberry Pi 5.** Conecte os periféricos conforme a [pinagem do módulo embarcado](Reconhecimento_Facial0.5/README.md). Na placa, instale as dependências e o modelo facial. Siga a indicação de reinicialização do instalador para aplicar a configuração dos barramentos.

```bash
cd Reconhecimento_Facial0.5
sudo bash instalar_dependencias_pi5.sh
```

**4. Executar os dois serviços.** Abra dois terminais na Raspberry Pi, ambos na raiz do repositório. O primeiro processa as fotos enviadas pelo app. O segundo atende as tentativas de entrada.

```bash
# Terminal 1
cd Reconhecimento_Facial0.5
.venv/bin/python integracao_firebase.py
```

```bash
# Terminal 2
cd Reconhecimento_Facial0.5
.venv/bin/python catraca_firebase.py --camera 0 --sem-janela
```

Para outro índice de webcam, ajuste `--camera`. O [guia da Raspberry Pi](Reconhecimento_Facial0.5/README.md) também descreve a inicialização automática dos serviços com systemd, os parâmetros de calibração e os testes do módulo.

## Onde encontrar cada parte

| Caminho | Conteúdo |
|---|---|
| [app-mobile/](app-mobile/) | Aplicativo Flutter e integração Android. |
| [Reconhecimento_Facial0.5/](Reconhecimento_Facial0.5/) | Reconhecimento facial, integração com o Firebase, controle dos periféricos e instalação na Raspberry Pi. |
| [database/](database/) | API auxiliar e rotinas de integração com o banco. |
| [tests/](tests/) | Testes das regras de acesso do Firestore. |
| [PERFIS_VISITANTES.md](PERFIS_VISITANTES.md) | Perfis, emissão, validade e revogação de acessos de visitantes. |
