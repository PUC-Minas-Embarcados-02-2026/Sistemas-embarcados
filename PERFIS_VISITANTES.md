# Perfis (aluno, professor, funcionário) e cadastro de visitantes

## O que mudou

**Cadastro.** A tela "Complete seu cadastro" agora pede **"Eu sou"**: Aluno, Professor
ou Funcionário. O perfil é obrigatório e fica em `usuarios/{uid}.perfil`
(`aluno`, `professor` ou `funcionario`). Depois de gravado, o aplicativo não consegue
mudá-lo (as regras do Firestore bloqueiam). O perfil aparece como selo no cartão
de "Meu perfil".

**Contas antigas** (criadas antes desta atualização, sem perfil) veem em "Meu perfil"
o bloco "Qual é o seu perfil?" e podem escolher **uma única vez**.

**Visitantes.** Quem é Funcionário e já está com o cadastro **ativo** (foto aprovada)
vê o botão **Visitantes** em "Meu perfil". Lá cadastra visitantes que entram por:

- **Cartão de acesso**: informa o código (UID) do cartão ou lê pelo celular (Android com NFC).
  Libera na hora.
- **Reconhecimento facial**: marca que o visitante autorizou o uso da imagem, tira a foto
  (a câmera traseira vale) e o `integracao_firebase.py` valida. Libera quando a foto vira "pronto".

Todo visitante tem **validade** (Hoje, 7 dias ou 30 dias; o máximo aceito pelas regras é 90 dias)
e pode ser **revogado** pelo funcionário que o cadastrou. Cada funcionário só enxerga os
próprios visitantes.

## Dados no Firestore

`visitantes/{id}`: `nome`, `cadastradoPor` (uid do funcionário), `cadastradoPorNome`,
`metodo` (`cartao` ou `facial`), `ativo`, `validoAte`, `criadoEm`, `atualizadoEm` e:

- cartão: `cartaoUid` (maiúsculas, 4 a 20 caracteres hexadecimais);
- facial: `consentimento`, `fotoRosto`, `fotoVersao`, `facialStatus`, `cadastroConcluido`...
  (mesmos campos de `usuarios`, por isso o mesmo processador de fotos serve).

A coleção `acessos` passa a registrar também o campo `perfil` (`aluno`, `professor`,
`funcionario` ou `visitante`).

## Como aplicar

1. Copie os arquivos deste pacote por cima do projeto, mantendo as pastas.
2. **Publique `firestore.rules`** no Firebase (Firestore Database → Regras). Sem isso, o
   cadastro com perfil e os visitantes são recusados com `permission-denied`.
   Publique as regras junto com o app novo: um app antigo, sem perfil, não consegue mais criar cadastro.
3. `cd app-mobile && flutter pub get && flutter analyze && flutter test && flutter run`
   (não foi adicionada nenhuma dependência).
4. Para visitantes com rosto, mantenha `integracao_firebase.py` aberto; para entrar pela webcam,
   `catraca_firebase.py`. Os dois já leem `usuarios` **e** `visitantes`.
5. Para visitantes com cartão, a API (`database/api.py`, rota `/rfid/<uid>`) procura primeiro em
   `usuarios.rfid` e depois nos visitantes com acesso ativo e dentro da validade.

## Testes

```powershell
cd tests\rules ; npm test                      # regras do Firestore (precisa do emulador)
cd Reconhecimento_Facial0.3 ; python -m pytest tests
cd database ; python -m pytest teste_visitante_cartao.py
cd app-mobile ; flutter test
```

## Limites desta versão

- **O perfil é declarado pela própria pessoa.** Quem escolhe "Funcionário" já pode cadastrar
  visitantes (e, portanto, liberar a entrada de alguém). Para exigir conferência da
  administração, grave `perfilVerificado: true` com o Firebase Admin nos funcionários reais e
  acrescente a condição indicada no comentário de `funcionarioAtivo()` em `firestore.rules`.
- Foto de visitante recusada: revogue e cadastre de novo (não há "tirar outra foto" para visitante).
- A lista de visitantes baixa a foto junto com cada cadastro; para muitos visitantes vale mover a foto
  para uma subcoleção.
- Dois cartões iguais em `usuarios.rfid` e visitantes: vence o cadastro de pessoa.
- Continua sendo demo supervisionada: liberação simulada na tela, sem servo.
