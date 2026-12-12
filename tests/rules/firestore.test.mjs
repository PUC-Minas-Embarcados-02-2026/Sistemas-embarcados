import { after, before, beforeEach, test } from 'node:test';
import { readFile } from 'node:fs/promises';
import { initializeTestEnvironment, assertFails, assertSucceeds } from '@firebase/rules-unit-testing';
import { Bytes, Timestamp, addDoc, collection, deleteDoc, deleteField, doc, getDoc, getDocs, query, serverTimestamp, setDoc, updateDoc, where } from 'firebase/firestore';

let env;
const projeto = 'demo-puc-access';
before(async () => {
  env = await initializeTestEnvironment({
    projectId: projeto,
    firestore: { rules: await readFile(new URL('../../firestore.rules', import.meta.url), 'utf8') },
  });
});
beforeEach(async () => { await env.clearFirestore(); });
after(async () => { await env?.cleanup(); });

function banco(uid = 'alice') {
  return env.authenticatedContext(uid, { email: `${uid}@example.com` }).firestore();
}
function cadastro(uid = 'alice', versao = 'foto-1') {
  return {
    uid, email: `${uid}@example.com`, nome: 'Pessoa de teste', perfil: 'aluno',
    consentimento: true, cadastroConcluido: false, fotoVersao: versao,
    facialStatus: 'pendente', facialMensagem: 'Aguardando validação da foto.',
    atualizadoEm: serverTimestamp(), criadoEm: serverTimestamp(), fotoSalvaEm: serverTimestamp(),
    fotoRosto: Bytes.fromUint8Array(new Uint8Array([1, 2, 3])), fotoTamanhoBytes: 3,
  };
}

test('conta cria e lê seu cadastro', async () => {
  const ref = doc(banco(), 'usuarios/alice');
  await assertSucceeds(setDoc(ref, cadastro()));
  await assertSucceeds(getDoc(ref));
});

test('anônimo não lê nem grava cadastro', async () => {
  const ref = doc(env.unauthenticatedContext().firestore(), 'usuarios/alice');
  await assertFails(getDoc(ref));
  await assertFails(setDoc(ref, cadastro()));
});

test('outra conta não lê nem altera e não pode listar usuários', async () => {
  await setDoc(doc(banco(), 'usuarios/alice'), cadastro());
  const bob = banco('bob');
  await assertFails(getDoc(doc(bob, 'usuarios/alice')));
  await assertFails(setDoc(doc(bob, 'usuarios/alice'), cadastro('bob')));
  await assertFails(getDocs(collection(banco(), 'usuarios')));
});

test('não aceita identidade forjada, senha ou aprovação pelo cliente', async () => {
  const ref = doc(banco(), 'usuarios/alice');
  for (const adulteracao of [
    { uid: 'bob' }, { email: 'bob@example.com' }, { senha: 'segredo' },
    { facialStatus: 'pronto', cadastroConcluido: true }, { facialEmbedding: [1, 2] },
    { facialResultadoVersao: 'foto-1' }, { consentimento: false },
  ]) {
    await assertFails(setDoc(ref, { ...cadastro(), ...adulteracao }));
  }
});

test('valida tamanho da foto e não permite excluir cadastro pelo cliente', async () => {
  const ref = doc(banco(), 'usuarios/alice');
  await assertFails(setDoc(ref, { ...cadastro(), fotoTamanhoBytes: 10 }));
  await assertFails(setDoc(ref, {
    ...cadastro(), fotoRosto: Bytes.fromUint8Array(new Uint8Array(716801)), fotoTamanhoBytes: 716801,
  }));
  await assertSucceeds(setDoc(ref, cadastro()));
  await assertFails(deleteDoc(ref));
});

test('Python/Admin aprova; cliente só pode reenviar removendo resultado anterior', async () => {
  const ref = doc(banco(), 'usuarios/alice');
  await setDoc(ref, cadastro());
  await env.withSecurityRulesDisabled(async (context) => {
    await updateDoc(doc(context.firestore(), 'usuarios/alice'), {
      facialStatus: 'pronto', cadastroConcluido: true, facialEmbedding: [0.1, 0.2],
      facialModelo: 'modelo', facialFotoHash: 'hash', facialResultadoVersao: 'foto-1',
      facialProcessadoEm: serverTimestamp(),
    });
  });
  await assertSucceeds(getDoc(ref));
  const novo = cadastro('alice', 'foto-2');
  delete novo.criadoEm;
  await assertFails(setDoc(ref, novo, { merge: true }));
  await assertSucceeds(setDoc(ref, {
    ...novo, facialEmbedding: deleteField(), facialModelo: deleteField(),
    facialFotoHash: deleteField(), facialResultadoVersao: deleteField(), facialProcessadoEm: deleteField(),
  }, { merge: true }));
  await assertFails(setDoc(ref, novo, { merge: true })); // versão repetida
});

test('coleções antigas e registros de acesso não ficam públicos', async () => {
  for (const caminho of ['usuario/antigo', 'acessos/evento']) {
    await assertFails(getDoc(doc(banco(), caminho)));
    await assertFails(setDoc(doc(banco(), caminho), { nome: 'teste' }));
  }
});

test('reenvio preserva RFID do administrador e não permite adulterá-lo', async () => {
  const ref = doc(banco(), 'usuarios/alice');
  await setDoc(ref, cadastro());
  await env.withSecurityRulesDisabled(async (context) => {
    await updateDoc(doc(context.firestore(), 'usuarios/alice'), { rfid: 'ABC123' });
  });
  const novo = cadastro('alice', 'foto-2');
  delete novo.criadoEm;
  await assertFails(setDoc(ref, { ...novo, rfid: 'OUTRO' }, { merge: true }));
  await assertSucceeds(setDoc(ref, novo, { merge: true }));
});

test('cliente edita só o nome, sem alterar foto, status ou RFID', async () => {
  const ref = doc(banco(), 'usuarios/alice');
  await setDoc(ref, cadastro());
  await assertSucceeds(updateDoc(ref, { nome: 'Novo Nome', atualizadoEm: serverTimestamp() }));
  await assertFails(updateDoc(ref, { nome: '', atualizadoEm: serverTimestamp() }));
  await assertFails(updateDoc(ref, { nome: 'x'.repeat(201), atualizadoEm: serverTimestamp() }));
  await assertFails(updateDoc(ref, { nome: 'Outro', atualizadoEm: serverTimestamp(), facialStatus: 'pronto' }));
  await assertFails(updateDoc(ref, { nome: 'Outro', atualizadoEm: serverTimestamp(), rfid: 'X' }));
  await assertFails(updateDoc(doc(banco('bob'), 'usuarios/alice'), { nome: 'Invasor', atualizadoEm: serverTimestamp() }));
});

test('cadastro aceita a escolha de NFC e ela pode ser mudada depois', async () => {
  const ref = doc(banco(), 'usuarios/alice');
  await assertSucceeds(setDoc(ref, { ...cadastro(), nfcAutorizado: false, nfcDecididoEm: serverTimestamp() }));
  await assertSucceeds(updateDoc(ref, { nfcAutorizado: true, nfcDecididoEm: serverTimestamp() }));
  await assertSucceeds(updateDoc(ref, { nfcAutorizado: false, nfcDecididoEm: serverTimestamp() }));
});

test('escolha de NFC rejeita valor inválido, campos extras e outra conta', async () => {
  const ref = doc(banco(), 'usuarios/alice');
  await assertFails(setDoc(ref, { ...cadastro(), nfcAutorizado: 'sim', nfcDecididoEm: serverTimestamp() }));
  await setDoc(ref, cadastro());
  await assertFails(updateDoc(ref, { nfcAutorizado: 'sim', nfcDecididoEm: serverTimestamp() }));
  await assertFails(updateDoc(ref, { nfcAutorizado: true, nfcDecididoEm: serverTimestamp(), rfid: 'X' }));
  await assertFails(updateDoc(ref, { nfcAutorizado: true, nfcDecididoEm: serverTimestamp(), facialStatus: 'pronto' }));
  await assertFails(updateDoc(doc(banco('bob'), 'usuarios/alice'), { nfcAutorizado: true, nfcDecididoEm: serverTimestamp() }));
});

test('passe NFC exige cadastro aprovado, consentimento e um código válido do próprio usuário', async () => {
  const ref = doc(banco(), 'passesNfc/alice');
  const passe = { passe: 'ab'.repeat(16), emitidoEm: serverTimestamp() };
  const usuario = doc(banco(), 'usuarios/alice');
  await setDoc(usuario, { ...cadastro(), nfcAutorizado: true, nfcDecididoEm: serverTimestamp() });
  await assertFails(setDoc(ref, passe));

  await env.withSecurityRulesDisabled(async (context) => {
    await updateDoc(doc(context.firestore(), 'usuarios/alice'), {
      cadastroConcluido: true, facialStatus: 'pronto',
    });
  });
  await assertFails(setDoc(ref, { ...passe, passe: 'curto' }));
  await assertFails(setDoc(ref, { ...passe, emitidoEm: new Date(0) }));
  await assertFails(setDoc(doc(banco('bob'), 'passesNfc/alice'), passe));
  await assertSucceeds(setDoc(ref, passe));
  await assertSucceeds(setDoc(ref, { ...passe, passe: 'cd'.repeat(16) }));
  await assertFails(getDoc(ref));
  await assertFails(deleteDoc(ref));
  await updateDoc(usuario, { nfcAutorizado: false, nfcDecididoEm: serverTimestamp() });
  await assertFails(setDoc(ref, passe));
});

// ---------- Perfil: aluno, professor ou funcionário ----------

test('cadastro exige um perfil válido: aluno, professor ou funcionário', async () => {
  const semPerfil = cadastro();
  delete semPerfil.perfil;
  await assertFails(setDoc(doc(banco(), 'usuarios/alice'), semPerfil));
  for (const invalido of ['diretor', '', 'ALUNO', 1, null]) {
    await assertFails(setDoc(doc(banco(), 'usuarios/alice'), { ...cadastro(), perfil: invalido }));
  }
  for (const perfil of ['aluno', 'professor', 'funcionario']) {
    const uid = `conta-${perfil}`;
    await assertSucceeds(setDoc(doc(banco(uid), `usuarios/${uid}`), { ...cadastro(uid), perfil }));
  }
});

test('o perfil não muda pelo aplicativo depois de gravado', async () => {
  const ref = doc(banco(), 'usuarios/alice');
  await setDoc(ref, cadastro());
  await assertFails(updateDoc(ref, { perfil: 'funcionario', atualizadoEm: serverTimestamp() }));
  const novo = cadastro('alice', 'foto-2');
  delete novo.criadoEm;
  await assertFails(setDoc(ref, { ...novo, perfil: 'funcionario' }, { merge: true }));
  await assertSucceeds(setDoc(ref, novo, { merge: true })); // mesma foto nova, perfil igual
});

test('conta antiga sem perfil informa o perfil uma única vez', async () => {
  const antigo = cadastro();
  delete antigo.perfil;
  antigo.criadoEm = new Date(0);
  antigo.atualizadoEm = new Date(0);
  antigo.fotoSalvaEm = new Date(0);
  await env.withSecurityRulesDisabled(async (context) => {
    await setDoc(doc(context.firestore(), 'usuarios/alice'), antigo);
  });
  const ref = doc(banco(), 'usuarios/alice');
  await assertFails(updateDoc(ref, { perfil: 'diretor', atualizadoEm: serverTimestamp() }));
  await assertFails(updateDoc(ref, { perfil: 'professor', atualizadoEm: serverTimestamp(), rfid: 'X' }));
  await assertFails(updateDoc(doc(banco('bob'), 'usuarios/alice'), { perfil: 'professor', atualizadoEm: serverTimestamp() }));
  await assertSucceeds(updateDoc(ref, { perfil: 'professor', atualizadoEm: serverTimestamp() }));
  await assertFails(updateDoc(ref, { perfil: 'funcionario', atualizadoEm: serverTimestamp() }));
});

// ---------- Visitantes cadastrados por funcionários ----------

async function prepararConta(uid, perfil, { ativo = true } = {}) {
  await setDoc(doc(banco(uid), `usuarios/${uid}`), { ...cadastro(uid), perfil });
  if (ativo) {
    await env.withSecurityRulesDisabled(async (context) => {
      await updateDoc(doc(context.firestore(), `usuarios/${uid}`), {
        cadastroConcluido: true, facialStatus: 'pronto',
      });
    });
  }
}
const daquiA = (ms) => Timestamp.fromDate(new Date(Date.now() + ms));
const HORA = 3600 * 1000;
const DIA = 24 * HORA;

function visitanteCartao(uid = 'func', extra = {}) {
  return {
    nome: 'Visitante de teste', cadastradoPor: uid, cadastradoPorNome: 'Funcionária',
    metodo: 'cartao', ativo: true, validoAte: daquiA(2 * HORA),
    criadoEm: serverTimestamp(), atualizadoEm: serverTimestamp(), cartaoUid: 'B79F1415',
    ...extra,
  };
}
function visitanteFacial(uid = 'func', extra = {}) {
  const base = visitanteCartao(uid);
  delete base.cartaoUid;
  return {
    ...base, metodo: 'facial', consentimento: true, cadastroConcluido: false,
    fotoVersao: 'v1', facialStatus: 'pendente', facialMensagem: 'Aguardando validação da foto.',
    fotoRosto: Bytes.fromUint8Array(new Uint8Array([1, 2, 3])), fotoTamanhoBytes: 3,
    fotoSalvaEm: serverTimestamp(), ...extra,
  };
}

test('funcionário com cadastro ativo cadastra visitante por cartão ou por rosto', async () => {
  await prepararConta('func', 'funcionario');
  const db = banco('func');
  await assertSucceeds(addDoc(collection(db, 'visitantes'), visitanteCartao()));
  await assertSucceeds(addDoc(collection(db, 'visitantes'), visitanteFacial()));
});

test('aluno, professor e funcionário com cadastro pendente não cadastram visitante', async () => {
  await prepararConta('aluno1', 'aluno');
  await prepararConta('prof1', 'professor');
  await prepararConta('func-pendente', 'funcionario', { ativo: false });
  for (const uid of ['aluno1', 'prof1', 'func-pendente']) {
    await assertFails(addDoc(collection(banco(uid), 'visitantes'), visitanteCartao(uid)));
    await assertFails(addDoc(collection(banco(uid), 'visitantes'), visitanteFacial(uid)));
  }
  await assertFails(addDoc(collection(banco('sem-conta'), 'visitantes'), visitanteCartao('sem-conta')));
  await assertFails(addDoc(collection(env.unauthenticatedContext().firestore(), 'visitantes'), visitanteCartao()));
});

test('visitante rejeita cartão inválido, validade fora do limite e dados forjados', async () => {
  await prepararConta('func', 'funcionario');
  const colecao = collection(banco('func'), 'visitantes');
  for (const adulteracao of [
    { cartaoUid: 'xyz' }, { cartaoUid: 'b79f1415' }, { cartaoUid: 'AB' }, { cartaoUid: 'A'.repeat(21) },
    { validoAte: daquiA(-HORA) }, { validoAte: daquiA(91 * DIA) }, { validoAte: 'amanhã' },
    { ativo: false }, { nome: '' }, { nome: 'x'.repeat(201) },
    { cadastradoPor: 'outro' }, { metodo: 'senha' }, { facialStatus: 'pronto' },
    { criadoEm: new Date(0) },
  ]) {
    await assertFails(addDoc(colecao, visitanteCartao('func', adulteracao)));
  }
  await assertSucceeds(addDoc(colecao, visitanteCartao('func', { validoAte: daquiA(90 * DIA - HORA) })));
});

test('visitante facial não nasce aprovado nem aceita foto de tamanho inconsistente', async () => {
  await prepararConta('func', 'funcionario');
  const colecao = collection(banco('func'), 'visitantes');
  for (const adulteracao of [
    { facialStatus: 'pronto' }, { cadastroConcluido: true }, { facialEmbedding: [0.1] },
    { consentimento: false }, { fotoTamanhoBytes: 10 },
    { fotoRosto: Bytes.fromUint8Array(new Uint8Array(716801)), fotoTamanhoBytes: 716801 },
    { cartaoUid: 'B79F1415' },
  ]) {
    await assertFails(addDoc(colecao, visitanteFacial('func', adulteracao)));
  }
});

test('cada funcionário lê e lista só os próprios visitantes', async () => {
  await prepararConta('func', 'funcionario');
  await prepararConta('func2', 'funcionario');
  const ref = await addDoc(collection(banco('func'), 'visitantes'), visitanteCartao());
  await assertSucceeds(getDoc(doc(banco('func'), `visitantes/${ref.id}`)));
  await assertSucceeds(getDocs(query(collection(banco('func'), 'visitantes'), where('cadastradoPor', '==', 'func'))));
  await assertFails(getDoc(doc(banco('func2'), `visitantes/${ref.id}`)));
  await assertFails(getDocs(query(collection(banco('func2'), 'visitantes'), where('cadastradoPor', '==', 'func'))));
  await assertFails(getDocs(collection(banco('func'), 'visitantes'))); // sem filtro
});

test('funcionário só revoga o acesso do visitante, sem reativar, editar ou apagar', async () => {
  await prepararConta('func', 'funcionario');
  await prepararConta('func2', 'funcionario');
  const ref = await addDoc(collection(banco('func'), 'visitantes'), visitanteCartao());
  const alvo = doc(banco('func'), `visitantes/${ref.id}`);
  await assertFails(updateDoc(alvo, { validoAte: daquiA(30 * DIA), atualizadoEm: serverTimestamp() }));
  await assertFails(updateDoc(alvo, { cartaoUid: 'AAAAAAAA', atualizadoEm: serverTimestamp() }));
  await assertFails(updateDoc(alvo, { ativo: false, nome: 'Outro', atualizadoEm: serverTimestamp() }));
  await assertFails(updateDoc(doc(banco('func2'), `visitantes/${ref.id}`), { ativo: false, atualizadoEm: serverTimestamp() }));
  await assertFails(deleteDoc(alvo));
  await assertSucceeds(updateDoc(alvo, { ativo: false, atualizadoEm: serverTimestamp() }));
  await assertFails(updateDoc(alvo, { ativo: true, atualizadoEm: serverTimestamp() }));
});
