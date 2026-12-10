# Command-backed Flow candidate on iOS

This increment is source-only. `FlowConversationModel.open` uses the actual
session lifecycle, encrypted report outbox and authenticated command controller.
`AppShellView` accepts an explicitly supplied model/capture capability only at
its existing Debug conversational-preview root. No release factory, launch flag,
backend capability or route is activated. With no injection the previous root
is unchanged. The existing `.flowChat` destination and “Conversas anteriores”
secondary entry preserve the old conversation; the journal covers new commands.

## Source and composition

- Text is the original UTF-16 source, with optional explicit meal selection.
  The model freezes a prepared UUID/body before enqueue and keeps it across
  local persistence uncertainty. A newer unsent draft survives the older reply.
- Photo/camera/gallery/recording/audio import reuse `MealMediaStager`,
  `MealCameraCover` and `MealAudioRecorderView`. The picker-open patient/epoch
  identity stays fixed through preparation. No old meal-draft extractor runs.
- `ConversationMealMediaService` uses the actual media repository with the
  original patient header, original Auth lease and no mutation 401 replay.
  Upload tickets remain in RAM. The exact media command is encrypted BEFORE
  requesting processing, so a cold reopen resumes its original asset/UUID/body.
  Processing first reads the asset; already-processing work only polls. Unknown
  processing outcomes have no automatic POST retry. Explicit resume reuses its
  stable processing key. No media URL, transcript, calorie or success is invented.
- Logout revokes grants synchronously, cancels owned work and clears RAM/local
  staged handles. An uncertain or queued remote asset is never deleted on logout.

## Journal and terminal delivery

`MobileConversationHistoryRepository` applies the existing scoped HTTP transport
and closed protocol headers/envelope. Every read checks the original lease and
revocable Auth/patient/epoch observation before and after awaiting the network.
The journal uses opaque cursors, explicit pages, server descending order and
cross-page order/duplicate guards. The view reverses that order for a chronological
conversation. It does not create a local timestamp or offset cursor.

Remote/local command copies deduplicate only by actual command UUID and original
hash inside the same patient/epoch. A journal read alone never acknowledges a
report. A saved remote item with unresolved local delivery offers GET confirmation
synchronization, rather than blindly POSTing or fabricating another intent.

A durable `not_recorded` state is not a saved meal. Its original source/identity
remains unchanged. A linked answer is unavailable in this protocol: a short answer
such as “30g” cannot silently clone or rewrite the report. An explicit independent
report action opens an empty composer and retains the old decision in history.

The separate `closeTerminalDelivery` controller capability accepts only the actual
owned journal adapter's read and the same current observation grant. Its closed
negative receipt, original command, ticket, body/hash, patient/epoch and time
binding must match. Only dispatched non-reset work can close. Removal is atomic
under the lifecycle gate and file lock. No saved-food event or reward is emitted.
A synchronous in-session delivered-ID guard is recorded after successful rename,
before leaving that gate, to reject a late prepared enqueue. Storage failure
preserves the previous ciphertext and installs no guard. Unknown/unproven,
legacy, reset or foreign entries are preserved; there is no eviction policy.

## Current facts and historical presentation

A fresh owned `/meal` read supplies only current consumed food facts, quantity
references, revision and server actions. Null current data or nutrition remains
unavailable. Original six-section feedback is the direct response only when an actual owned
current group proves the same immutable receipt, lineage, item IDs, names,
canonical quantities, macros, provenance, meal and time. Revision0 alone is
insufficient. Otherwise it stays separate in a historical disclosure. A newer
owned journal edit invalidates an older cached group and prompts another owned
GET; no old macros are presented as current. The original receipt and numbers
never change after an edit.
The actual QA fixture demonstrates original whey30g alongside current whey35g;
current calories/macros come from the group, not from recalculation or old feedback.

Only the factual saved event advances the model's saved-effect revision. The
candidate shell then invalidates/loads the official Today and History readers
under its existing owner gate. Their independent failure does not revoke the
ACK or repeat a write. The existing quantity draft helper preserves authored
mL/scoop conversions without rounding the original mass or inventing calories,
candidate attribution, operation UUIDs or eligibility.

## Qualification and remaining activation gates

Portable tests exercise actual controller/URLProtocol/disk paths, exact TypeScript
and actual local HTTP fixtures, cold restart, account/epoch changes, unknown
outcomes, owned media, terminal cleanup, paging and current-vs-historical facts.
The iOS renderer probe and focused native app compile are separate gates. Portable
macOS fixture setup uses private synthetic staging files because the host refuses
the iOS data-protection write option; iOS tests retain the real protected stager.
No production staging code is weakened.

This is not native-to-real-server, provider, physical-device or staging E2E proof.
Save/Undo controls remain uncomposed until the durable edit core and its actual
HTTP/controller/reconciliation, server CAS and final native binding are
qualified together. Linked clarification, workout commands and broader planned features
remain separate. No old writer fallback, dummy successful save, model-generated
nutrition, new paid environment or production deployment is introduced.

Independent-review product rules are implemented as follows:

- All six literal server sections appear directly for proven unchanged v2
  facts. Edited, unknown, mismatched or unavailable lineage stays historical;
  optional feedback failure still never revokes the factual ACK.
- Before enqueue, original text/caption/meal selection stays visibly locked
  during media preparation and any persistence uncertainty. Explicit retry
  preserves that same UUID/body. The actual queued-only discard gate, or a
  gated proof of no local entry, may release only that captured draft ID;
  unknown work stays protected. A newer draft remains editable after successful
  persistence while the older POST is still pending.
- The composer content is a reusable actual component inside the existing
  persistent viewport. Native probes verify exact read-only source and meal
  labels and the absence of editable original controls; they do not exercise a
  production/staging provider or physical phone.

The separate encrypted edit store/session core is present. Actual edit HTTP,
controller, replay/ACK composition and Save/Undo UI still require qualification,
as do linked clarification and release activation. No route or flag is enabled.

## Conversa mais rápida (Entregas 1 e 2 do app, 09/12/2026)

O que mudou para a pessoa e as garantias que continuam valendo.

**Bolha na hora.** Ao tocar em enviar, a frase aparece como bolha de saída
antes da resposta do servidor (`FlowNeutralIntakeModel.sendingLine`). A
linha de espera diz em que passo o envio está: "Enviando…", "Enviando foto…",
"Lendo a foto…", "Flow está analisando…"; aos 8 s, "Ainda analisando, só mais
um pouco…"; aos 30 s, avisa que a mensagem está guardada e não se perde
(`sendStage`, `FlowCopy.sendStage`). A bolha some no logout e na troca de
conta, e não é permissão para enviar nada.

**Quadro congelado.** Enquanto a sessão é verificada, as linhas que estavam
na tela continuam lá, sem botões (`isFrozen`). Só valem para a mesma conta.
O quadro não mostra comentário clínico (só fatos e as palavras da pessoa) e
some assim que a sessão é revogada. Ele cai quando a verificação termina,
quando ela não devolve o acesso
(`dropFrozenFrame`), na troca de conta (`acceptParent`) e no logout
(`invalidateSynchronously`).

**Conferência automática.** Uma mensagem de resultado desconhecido (enviada
sem resposta, ou com `unknownOutcome`) é conferida sozinha em 2, 4, 8, 15, 30
e 60 s. É só a reconciliação de leitura: o GET da mensagem, reaproveitando o
acesso já aceito enquanto ele vale (sem esconder a tela); se não houver
acesso válido, faz antes o GET da sessão, como a conferência manual
(`reconcileKeepingScope`).
Nunca envia, reenvia ou continua: "Tentar de novo" segue sendo um toque da
pessoa, depois de uma leitura que prove ausência. Mensagens na fila, retidas,
não registradas ou já resolvidas não são conferidas. A conferência não troca
o aviso de erro que a pessoa está lendo (só apaga um aviso de conexão
depois de chegar ao servidor), para na troca de conta, no logout e na sessão
revogada, e pausa quando a pessoa sai da conversa. Quando as tentativas
acabam, o botão manual "Ver se já foi registrada" volta.

**Menos espera.** Trocar de aba não cancela o envio (só pausa leituras). As
cópias do transporte com limite de resposta maior usam a mesma conexão. A
leitura da foto pergunta em intervalos curtos (0,4 s subindo até 1,5 s, com o
mesmo prazo total). O controle da entrada neutra abre em paralelo com o resto
da conversa e é fechado em qualquer falha da abertura. Com páginas antigas
abertas, a atualização do histórico lê só a página mais nova e mantém as
antigas, desde que ela ainda alcance a mensagem mais nova da tela; se não
alcançar, lê tudo como antes, com as mesmas travas de pino. As miniaturas de
foto ficam num cache só em memória, esvaziado no segundo plano, no logout e
na troca de conta (uma leitura iniciada antes não volta a preencher o cache).
A lista preguiçosa (`LazyVStack`) ficou para depois: com as seis listas atuais
ela mantém vivo o carregador da abertura fora da tela; entra junto com a
transcrição única da Entrega 3.

**Linguagem.** As frases da conversa ficam em `FlowCopy.swift`. Um teste
proíbe na tela "original", "relato", "factual" e "protegid", e datas no
formato 2026-12-07; dias e refeições usam `BodyFlowDisplayFormat`.

## Entrega 3 — uma conversa só (09/12/2026, branch `ajudante/conversa-nova`)

- **Uma transcrição.** Antes a tela empilhava seis listas (histórico, diário
  antigo, conversas ligadas, registros salvos, mensagens novas e pendentes).
  Agora uma função pura, `FlowTranscriptReducer`, decide cada linha e o lugar
  dela, e a tela desenha cada linha num `LazyVStack`. As regras de cada lista
  antiga foram mantidas (nada aparece duas vezes, nada some); só a ordem é
  uma: mais antigo em cima, a pergunta aberta perto do campo de escrever.
- **Carregador da abertura.** O esqueleto da abertura fica fora do
  `LazyVStack` e é trocado pela lista quando o histórico chega. Assim ele não
  fica vivo fora da tela.
- **"Carregar mensagens anteriores"** fica no topo da conversa.
- **Erro.** "Não enviou." com o motivo, quando a mensagem certamente não
  saiu. "Tentar de novo" só envia quando a pessoa toca; nunca sozinho. Quando
  não dá para saber se chegou, o texto continua dizendo isso.
- **Card da refeição.** Usa o dado estruturado que já chega (o registro da
  bolha C1 e a refeição atual, quando o app já tem). Nada é lido do texto por
  prefixo e nada é somado no app.
- **Faixa "Hoje".** Fica fixa no topo, com dois anéis: calorias que restam
  para comida e proteína que falta. Mostra exatamente `remaining_food_kcal` e
  `protein_status.remaining_g` do `/today`: comida SEM exercício, como diz
  `docs/CALCULO-MPP.md`. Valor escondido pela política clínica não aparece.
  Tocar abre o Resumo do dia.
- **Conquista.** Aparece na conversa só quando o servidor diz
  `protein_status.status == "target_reached"`.
- **Bolhas.** Um estilo só: a pessoa à direita na cor da marca; o Flow à
  esquerda com o avatar.
- **Responder sem sair.** Para "Qual refeição?" e "Quanto?", botões de um
  toque acima do campo. "Mais opções" abre o formulário completo. O toque
  preenche o mesmo formulário e envia pelo mesmo caminho.
- **Foto.** Botão de câmera direto ao lado do "+": um toque até a câmera.
- **Conversa vazia.** Um convite e sugestões. A sugestão só preenche o campo
  (ou abre a câmera); quem envia é a pessoa.
- **Garantias mantidas.** Troca de conta, sessão revogada, guarda
  criptografada e "nunca reenviar sozinho" continuam nos mesmos modelos; as
  linhas novas só desenham e chamam as ações que já existiam.

