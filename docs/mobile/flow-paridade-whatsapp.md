# Flow igual ao WhatsApp — plano de paridade

Pedido do Roberto (03/11/2026, grupo do projeto): depois de cada registro, a
conversa do app deve mostrar "do mesmo jeito q estava configurado no whatsapp"
os valores aproximados de cada item da refeição ou atividade, os percentuais do
dia, o bloco 7.700 com o progresso e o comentário de educação alimentar; o chat
deve ser "como se a pessoa estivesse mesmo conversando com uma pessoa, um
treinador/nutricionista". Este documento compara o Flow de hoje com o agente do
WhatsApp (encerrado em 05/10/2026), item a item do grupo, e diz o que muda, em
que ordem e como medir.

Base: a conversa inteira do grupo (dez/2025 a nov/2026). Foram lidos o texto,
as imagens e os prints, e os áudios e vídeos foram transcritos localmente com
whisper, sem envio externo. O inventário, com a frase exata, a data, o autor e
o estado no app de cada item, fica fora do git, porque traz nomes e prints de
pacientes: `~/Library/Caches/performe-qa/whatsapp-inventario/` (`parte-NN.md`
e `parte-NN-estado.md`).

**Como ler este documento:**
- números do inventário;
- o que já foi corrigido;
- **estrutura do app** (onde cada coisa fica);
- **plano por item** (W1–W15);
- **contratos** entre servidor e app (C1–C5);
- **o que fica fora da conversa**;
- **sequência única** junto com o plano de fluidez (Ondas A–G);
- **perguntas ao Roberto**;
- pendências.

## Números do inventário

São **913 itens**: 404 bugs, 191 regras, 151 pedidos, 86 decisões, 50
elogios, 30 "já corrigido" e 1 outro. 647 itens são do agente do WhatsApp, 51
do app, 56 do cadastro e o restante da conversa geral ou do painel.

Estado de cada item no app em 09/12/2026. A primeira passada foi corrigida por uma conferência no código de 25 itens incertos, dos quais 23 mudaram de estado.

| Estado | Itens | O que quer dizer |
|---|---:|---|
| já certo no app | 301 | O Flow já faz como pedido. |
| corrigido nesta branch | 4 | P10-001, P10-002, P06-093 e P10-039, com golden da frase exata. |
| erro no app | 53 | Ainda erra. 31 são de leitura de foto (W9, congelada para o Luan), 15 de estimar em vez de bloquear (W3), 3 de cálculo com pendência já no doc (W13), 2 da agenda de reavaliação (W14), 1 de texto técnico no iOS (W6) e 1 de "Flow indisponível" (W12). |
| diferença do WhatsApp | 213 | Por contrato ou decisão. Por código: W2 35, W7 33, W11 25, W3 24, W5 22, W1 21, W9 15, W14 12, W4 8, W10 7, W13 4, W6 3, W12 2, W8 1, W15 1. |
| confirmar com o cliente | 18 | Cálculo pendente (déficit só depois do fechamento, bloco de 14 dias, descida gradual do déficit, §2c), pontuação e unidades. Viraram as perguntas do fim. |
| não se aplica | 157 | Só valia para o transporte WhatsApp ou para o painel, é comercial, ou foi substituído por decisão posterior. |
| fora da conversa | 167 | Cadastro, protocolo, fotos do corpo, reavaliação, conta. O plano deles está na seção própria. |

Dos 50 elogios, 14 já valem no app e 26 são diferenças: o app ainda não faz o
que o Roberto elogiou no WhatsApp (card depois de cada registro, comentário que
nomeia o prato, bom dia com o bloco, pergunta "adiciona ou corrige?").

## O que esta branch já corrige

Branch `claude/flow-paridade-whatsapp-5e4433`, sem push.

1. **Aviso do cálculo falando "do paciente" (P10-039).** O print do Roberto de
   23/10/2026 14:34 mostrava, na tela de proposta, o texto do motor: "Peça pro
   paciente descrever cada item separado com a quantidade". Agora a leitura da
   proposta pelo app (`read-model.ts`, campo `warnings`) reescreve as três
   frases do motor para a segunda pessoa (`patient-facing-warning.ts`). O texto
   do motor não muda, porque o legado e a estimativa de prato preparado comparam
   a frase exata.
   - Testes: `audit-12-09-app-warning-second-person.test.ts`, que também trava
     a lista de frases do motor, e `read-model.test.ts`.
2. **Correção digitada no chat somava ao dia (P10-001/002, P06-093).**
   O roteador das mensagens da conversa só conhecia relato, pergunta e
   saudação. "Subistitua o pepperoni por calabresa no jantar…" podia virar
   refeição nova e gravar a calabresa em cima do jantar. Agora o roteador
   devolve `not_reported` / `correction_request` em texto e áudio, nunca em
   foto. O Flow então responde com uma frase fixa: "não somei nada ao seu dia",
   e para corrigir, o lápis do item.
   - O detector (`chat-record-correction.ts`) é mais estreito que o do legado,
     porque um falso positivo deixa de registrar uma refeição real. Só contam
     pedidos explícitos (substitua/troca…por, corrige, apaga/exclui/remove,
     "Digo," no começo, "escrevi errado", "não é X, é Y"). Um verbo de
     consumo ou de treino na mesma mensagem anula ("Comi 2 pães, digo, 3").
   - O prompt do roteador não aprendeu o motivo novo: só o detector pode
     transformar um relato em correção.
   - A revisão adversarial (09/12/2026) passou cerca de 150 frases pelo
     detector e achou 5 problemas HIGH: o modelo barrando sozinho, "errei a
     dieta, comi…", "digo" no meio da frase, respostas curtas às perguntas de
     foto, e a resposta prometendo o que o detector não deixa. Todos foram
     corrigidos e travados no golden.
   - Continuam fora: correções sem pedido explícito ("Calabresa, não salame",
     "Foram 2 ovos, não 3", "Na verdade era calabresa"). Elas vão ao modelo
     como antes; é o W5.
   - Testes: `audit-12-09-chat-record-correction.test.ts`, com as frases exatas
     dos prints e os relatos reais que não podem ser barrados, mais
     `conversation-intake-router.test.ts` e `flow-chat-service.test.ts`.
   - O app iOS aceita o motivo novo sem mudança, porque valida o formato
     `[a-z_]`.

> RC P09-038 — cenário "não, um pão francês" (resposta à pergunta do agente)
> NÃO coberto nesta PR: no app a resposta curta vai ao modelo como relato,
> porque também responde às perguntas de foto do roteador (pendência da audit
> 2026-12-09; aplicar a correção ao item é o W5).
> RC P09-076 — cenário "escrevi que tinha sido grelhado" variante frase exata
> digitada NÃO coberta nesta PR (o grupo só tem o áudio; pendência da audit
> 2026-12-09).

## Estrutura do app: onde cada coisa do WhatsApp fica

**Como está hoje** (iOS, layout conversacional, conta real):

| Lugar | O que tem | Arquivo |
|---|---|---|
| Aba **Flow** | Conversa: texto, foto e áudio; resultado do registro numa bolha compacta; perguntas; lápis do item; lembrete de refeição no fim | `Features/FlowChat/FlowConversationView.swift` |
| Aba **Alimentação** | Dia/Semana, "Realizado" (totais e refeições) e "Planejado". Só leitura | `Features/Nutrition/NutritionWindowContentView.swift` |
| Aba **Treino** | "Realizado" (só leitura) e "Plano" (execução por séries) | `Features/Training/TrainingWindowRootView.swift` |
| Aba **Jornada** | Reavaliação, ranking/XP, gráficos, peso e % de gordura, Bloco 7.700 | `Features/Progress/ProgressRootView.swift` |
| Menu **Mais** | Resumo do dia (legado), Registrar (peso, hidratação), planos, biblioteca, "Conversas anteriores" (chat livre, só leitura) e Histórico (único lugar onde se exclui um item) | `App/AppShellView.swift:727-758` |
| **Perfil** | Objetivo, persona do coach, lembretes, tutorial, assinatura | `ProfileRootView` |

**O que isso significa para o pedido do Roberto** ("a aba como se fosse um chat do WhatsApp", 29/10 a 03/11):

- **A aba existe:** é a aba Flow, e as respostas a perguntas (`turn_reply`) já caem na mesma linha do tempo dos registros. A diferença está no que a aba mostra e em como mostra:
  1. **O registro esconde o que ele quer ver.** A bolha compacta mostra o total e duas frases do comentário. Os itens um a um ficam fechados em "Ver detalhes" (`ConversationFeedbackPresentationView(compact: true)`). No WhatsApp, os itens com kcal/P/C/G eram a primeira coisa. → A C1 manda três seções, e o app as mostra abertas, como três balões.
  2. **O chat livre está separado e só leitura.** O `POST /flow/chat`, com memória da conversa e política de linguagem do Flow, só aparece em Mais → "Conversas anteriores", sem envio. Na aba Flow, uma pergunta vira uma resposta curta e isolada do roteador, sem histórico.
     → Plano: perguntas e conversa livre (`not_reported` com motivo `question`) passam a ser respondidas pelo `processAuthenticatedMessage` (`mobile_flow`), com o histórico da conversa nova. Assim a aba Flow é um chat só, como o WhatsApp. Isso é servidor (`conversation-turn-replies.ts`) e não muda o contrato do app (`turn_reply` continua texto).
  3. **Três estilos visuais na mesma conversa:** bolha compacta, card de fundo secundário (`savedCard` e `linkedCard`) e linhas soltas. A Entrega 3 já os troca por uma transcrição única.
  4. **Excluir item só existe em Mais → Histórico.** → O W4 põe a lixeira ao lado do lápis no próprio registro da conversa.
  5. **Treino registrado não se edita em lugar nenhum.** → Plano: lápis no treino da conversa (duração, intensidade, tipo) com a mesma ideia da edição de refeição. Hoje "apaga o treino" pelo chat cai na resposta de correção, que fala do lápis da refeição.
  6. **20 textos técnicos** na conversa: "Relato original preservado", "Consultar status do original", "Um relato protegido precisa da sua revisão", "Escrever relato independente", "Relato histórico com anexo" e outros. → A Entrega 1 (FlowCopy) já cobre esses textos; a lista completa está no anexo do inventário.
- **Organização das abas** (Entrega 4 do plano de fluidez: o menu "Mais" some):
  - O peso, hoje só em Mais → Registrar, vai para a Jornada ou para o próprio Flow ("pesei 82,4 kg" registra; está nos pedidos do grupo).
  - O Histórico com exclusão vira desnecessário quando a conversa tem lixeira; a Alimentação ganha o mesmo lápis/lixeira por refeição.
  - "Resumo do dia" legado: o card do W1 e a faixa de números o substituem.
- **Bom dia (C5):** não há aviso de bom dia. Os lembretes de refeição são push opt-in, configurados em Perfil → Lembretes. O bom dia entra como primeiro balão do dia na aba Flow, com push opcional.

## Plano — em ordem de impacto para o Roberto

Cada item diz onde muda (motor `packages/agent`, respostas do servidor
`apps/admin/src/lib/mobile-api`, app iOS) e como medir. Os itens W1–W15 são os
mesmos códigos usados no inventário.

### W1 — Mensagem depois do registro no formato do WhatsApp

**Pedido:** P10-052/053 (03/11), P03-017 (itens um a um com kcal, P, C e G),
P06-095/097/098 (card depois de cada interação), P07-112 (card aprovado em
20/05: "Restam pra meta … ← só alimentação" e "Exercício … (acelera o processo,
não libera comer mais)"), P05-045/056 e P08-033/046/075 (balões separados, sem
partir bloco no meio: registro, card, comentário, engajamento).

**Hoje:** o registro sai como um cartão com seis seções geradas no servidor
(`registration-feedback-v3`). Os números estão certos e a comida não conta o
exercício, mas o texto tem data ISO ("No momento deste registro (2026-11-05):",
"Dia: 2026-11-05"), prefixos de auditoria ("Progresso consolidado no momento do
registro:") e não segue a ordem nem o visual do card do WhatsApp.

**Muda:**
- Servidor: a apresentação `conversation.feedback-presentation.v3`, pedida
  pelo app novo e sem migration (contrato C1). Ela traz três seções na ordem do
  WhatsApp: registro com os itens, card do dia e comentário. Cada seção leva
  fatos e texto. Por exemplo: "Consumido 1.407 de 1.843 kcal (76%)", "Restam
  436 kcal para a meta, só alimentação", "Exercício 467 kcal: acelera o
  processo, não libera comer mais", "Proteína 102 de 149 g (69%)", "Bloco
  7.700: 3.120 de 7.700 kcal (41%)". Sem data ISO; o dia é "hoje", "ontem" ou
  "terça, 5 de nov.".
- App: o leitor da v3 e o card da Entrega 3, com os itens abertos e não mais
  escondidos em "Ver detalhes", em três balões do Flow.
- Motor: nada; os números são os mesmos do recibo v3 já gravado.

**Medir:** um golden da apresentação v3 com o card de 20/05 (consumido 1.407, meta 1.843,
exercício 467) e um teste que falha se aparecer `\d{4}-\d{2}-\d{2}` ou
"consolidado" em qualquer seção. No simulador, gravar o registro de "arroz 100 g
e frango 120 g" e conferir que saem 3 balões.

### W2 — Comentário de educação alimentar feito por IA, com as regras do Roberto

**Pedido:**
- P10-036/045/046/047: "poderia dar as orientações do q comentar e deixar a IA
  livre".
- P08-059/060: troca coerente com o prato (farofa com menos bacon, não iogurte);
  comer algo calórico de vez em quando é normal.
- P08-074–077: nomear o item, e não citar açúcar ou manteiga que não estão no
  prato.
- P09-007/008/054/056/057: variar e usar o banco de frases.
- P09-063/080: exercício sempre positivo e genérico.
- P05-090/091: sem gíria.

**Hoje:** um dos oito textos fixos (`educationFor`), validados byte a byte pelo
iOS. O texto não nomeia o alimento e não varia. O WhatsApp usava
`generateEducationalComment` (Haiku), com essas regras e com as frases curadas.

**Muda:**
- Motor: um gerador para o Flow que reaproveite as regras de
  `educational-comment.ts` sem a identidade "Dr. Roberto/Método MPP" do prompt
  legado, porque a política do Flow proíbe os dois. Mantém os guardas
  `hasPhantomFoodMention` e `hasMoralizingEducationalTone`, e o texto fixo atual
  fica como reserva quando a IA falha ou passa de 8 s.
- Servidor: um catálogo novo (`registration.education.v2`) com proveniência
  `source: 'model'` e o texto guardado no registro, para que reler o histórico
  não chame a IA de novo.
- App: o leitor aceita a v2 (hoje "a different catalog needs a different
  reader").

**Medir:**
- Goldens com os pratos reais do grupo: farofa com bacon (03/06), frango
  grelhado vs. frito (10/07), torta (06/07), leite com whey. Cada um confere
  que o item é nomeado e que não aparece alimento ausente nem moralização.
- Taxa de reserva (fallback) menor que 5% nos registros do staging.
- Revisão do Roberto em 10 refeições dele.

### W3 — Estimar em vez de bloquear ou perguntar

**Pedido:**
- P10-017: "deixar pra a IA calcular a quantidade aproximada".
- P08-036/045/050/066: não perguntar molho, quantidade, tipo de carne.
- P07-071/087: "melhor acertar 85% sempre".
- P10-038/043/048/057: refeição que não salva.
- P06-102/111: nunca 0 kcal nem "sem match/confirma?".

**Hoje:**
- Um nome que o catálogo não qualifica bloqueia o registro ("O nome de um
  alimento não foi reconhecido pelo cálculo nutricional. Este envio não
  registrou consumo."). Casos: pão francês, bebida achocolatada, carne desfiada.
- A porção que falta vira pergunta.
- O WhatsApp estimava (LLM e reserva TACO).

**Muda:**
- Motor e servidor: `unqualified_whole_name` e `ambiguous_source_group` passam
  a registrar com estimativa marcada (`nutrition_source: 'estimate'`) em vez de
  bloquear. A pessoa ajusta pelo lápis.
- Porção ausente usa a porção padrão do alimento.
- É mudança de cálculo: código, teste e `docs/CALCULO-MPP.md` na mesma PR.
- Depende da medição do Luan: a leitura de foto está congelada, e as correções
  dele estão na branch `claude/performe-vision-correcoes-luan`, desligada. A
  decisão de 04/10 sobre portas de cálculo (Entrega 5 do plano de fluidez,
  "estimativa com botões de ajuste") vem antes.

**Medir:** golden com "pão francês com manteiga e 2 fatias de queijo" (25/06),
"bebida achocolatada" (22/10) e "carne desfiada com molho e milho" (23/10), que
registram com estimativa. Indicador no staging: a parcela de envios
`not_recorded` com motivo `unqualified_whole_name` cai a perto de zero.

**Feito (09/12/2026, branch `ajudante/w3-estimar`, decisão do Eduardo "Sim, estimar"):**
- Atrás da chave `MOBILE_CONVERSATION_ESTIMATE_UNRECOGNIZED_ENABLED`, desligada
  por padrão. Ligar no staging pede o ok do Eduardo.
- Na conversa do app, alimento digitado ou falado que o catálogo não reconhece
  é gravado com estimativa marcada (`llm_estimate`, sem `food_db_id`), em vez de
  "Este envio não registrou consumo". Nunca 0 kcal, exceto bebida zero (água,
  café ou chá sem leite em quantidade pequena gravam 0, que é o valor real).
  Vale para texto e nota de áudio.
- Porção que a pessoa não disse usa a porção padrão (`portion_reference`). A
  pessoa ajusta no lápis. Para alimento reconhecido, só quando a porção é
  segura: ingrediente, tempero, pó, cru, doce e prato sem categoria continuam
  perguntando a quantidade.
- Código de produto (SKU) e preparo ambíguo continuam perguntando, como antes
  (o preparo ambíguo de um nome estimado reabre a pergunta do nome).
- Regra e números: `docs/CALCULO-MPP.md` §9k. Golden
  `audit-12-09-estimate-instead-of-block.test.ts`; caminho inteiro do app em
  `conversation-meal-estimate-unrecognized.test.ts`.
- Sem migration: a fonte `llm_estimate` e a base `portion_reference` já eram
  aceitas pelo gravador, pelo app e pelo painel.
- Fica de fora: foto, com ou sem legenda (congelada), resposta a pergunta já
  aberta (inclui a resposta ao tipo de refeição de um relato de outro dia), contagem sem
  peso por unidade ("8 guiozas"), volume de bebida sem densidade, unidade sem
  número. As porções padrão são nossas; falta a confirmação do Roberto e a
  medição do Luan.

### W4 — Menos etapas: registrar direto, editar ou excluir depois

**Pedido:**
- P03-018: "Deve registra sempre".
- P10-037: "esses botões de confirmar o alimento não são necessários. Se a
  pessoa não quiser o alimento ela excluir".
- P10-040/050/051: "muitas etapas pra confirmar".
- P10-016: lápis e lixeira ao lado de cada item.

**Hoje:** o registro pelo chat é direto quando tudo é qualificado. Quando falta
algo, aparece a proposta com "Ainda não calculado" e uma confirmação.

**Muda:**
- Depois do W3 quase nada fica sem cálculo, então a proposta some do caminho
  comum.
- App: lixeira por item, ao lado do lápis que já existe.
- Servidor: excluir item usa a mesma edição ligada (edição com lista sem o
  item).

**Medir:** o número de toques do envio até o registro salvo; a meta é zero
depois de enviar. Teste de interface no simulador com "arroz 100 g, feijão 80 g,
bife 120 g".

### W5 — Correção pelo chat aplicada ao item

**Pedido:** P10-001/002 ("só o alimento solicitado"), P06-086/093/107/121,
P07-017/058/064/093/115, P09-038/065/068/069/076/078/083 (correção que soma ou
que não recalcula), P07-092 (a pergunta "adiciona ou corrige?" foi aprovada) e
P05-105 (aprender com as correções de sempre).

**Hoje:**
- O lápis recalcula a refeição e o dia, com desfazer em 5 minutos.
- A correção digitada já não soma (esta branch), mas também não é aplicada:
  o Flow explica o caminho do lápis.

**Muda (depois do W1):**
- Servidor: para `correction_request` com refeição do dia, propor a edição do
  item (o mesmo contrato da edição ligada), mostrar antes e depois, e gravar
  com um toque.
- Ambíguo entre adicionar e corrigir: perguntar "Adiciono ou corrijo?" (o
  modelo aprovado em 18/05).

**Medir:** golden do 16/07. O jantar com rap10, ovos, salame, tomate e queijo
recebe "Digo, salame por calabresa"; só o salame muda, e o dia passa de 1.629
para cerca de 1.613 kcal (números do diagnóstico de 16/07), sem duplicar os
outros quatro itens.

### W6 — Linguagem de pessoa, não de sistema

**Pedido:**
- P05-090/091/094/103/107 e P07-016/051/088: sem "streak", "match", "BF", "P/C"
  nem "Heads up".
- P01-041, P03-048/061 e P04-041/055/060: sem onboarding, TDEE, BMR, MPP,
  códigos ou erros internos.
- P10-039.

**Hoje:**
- A política do Flow (`flow-language-policy.ts`) cobre o chat livre.
- Os avisos do cálculo já falam com a pessoa (esta branch).
- Restam textos técnicos no iOS: "Pergunta observada, apenas para consulta",
  "Anexo do relato original" e "Relato com anexo".

**Muda:** o app troca esses textos, que já fazem parte da Entrega 1 do plano de
fluidez (FlowCopy). Esta branch não mexe nos arquivos `Features/FlowChat`,
porque outra sessão os edita.

**Medir:** um teste que varre as strings do Flow no iOS e as seções do servidor
atrás de uma lista proibida (paciente, match, streak, onboarding, TDEE, BMR,
MPP, consolidado, data ISO).

**Conferido no servidor em 09/12/2026:** os únicos textos da conversa com
palavra proibida são os cabeçalhos "Progresso consolidado no momento do
registro" e "O bloco consolidado não se aplicava…" das seções históricas
(`conversation-feedback-presentation-v2.ts` e
`conversation-meal-feedback-presentation.ts`), e o card do iOS não os mostra:
ele pega só a linha "Bloco 7.700:" e a de "Saldo total já consolidado:", e
reconhece essa última pelo texto exato. "Saldo total já consolidado" e "dias
consolidados" que a pessoa vê saem do próprio iOS
(`RegistrationFeedbackV2/V3Presentation.swift`). Trocar o texto no servidor
sozinho tiraria a linha do card; a troca é do iOS, junto com o servidor.

### W7 — Bom dia com o balanço de ontem e o bloco

**Pedido:**
- P03-063, P04-045, P05-011/025/097, P06-024/037 e P07-085/095: só a primeira
  mensagem do dia, com o balanço de ontem e o quanto falta do bloco (7.700 kcal
  ≈ 1 kg) e uma frase motivacional variável.
- P06-010: não perguntar do sono todo dia nem inventar sono.
- P08-017/018: anunciar o bloco fechado.

**Hoje:** não existe no app. O fechamento do dia roda no servidor e os números
aparecem na faixa "Hoje" e no progresso.

**Muda:**
- Servidor: ao abrir a conversa pela primeira vez no dia, uma mensagem do Flow
  com o fechamento de ontem (do snapshot do closer, nunca recalculado) e o bloco,
  usando as frases curadas de incentivo.
- Notificação opcional, opt-in como o lembrete de refeição.

**Medir:** golden com um snapshot de ontem (déficit, bloco 5.100 de 7.700) e
um dia sem registro, que não credita (P07-057). Uma única mensagem por dia.

### W8 — Tipo de refeição sem perguntar

**Pedido:** P09-072/074/075 (janelas de horário, ceia de madrugada, dia no fuso
do usuário) e P08-045/050 (não perguntar "qual refeição").

**Hoje:**
- Dia e hora seguem o fuso do aparelho, e o tipo sai da palavra ou da janela
  de horário.
- Se a janela de um texto for ambígua, o app não registra e pede o tipo
  (`meal_type_required`).

**Feito nesta branch (Onda A):** na sobreposição de janelas pessoais vale a
janela fixa do horário, para texto, áudio e foto. A refeição é salva e a troca
é pelo lápis (`resolveConversationMealTypeByHour`). Golden das 20:13 (P09-072)
e das 23:19 (P09-075) em `audit-12-09-meal-type-by-hour.test.ts`.

> RC P09-072 — variante "uma única janela pessoal de lanche cobre 20h" NÃO
> coberta: a rotina própria ainda decide. Relato de dia anterior sem tipo
> continua perguntando (pendência da audit 2026-12-09).

### W9 — Foto

**Pedido:**
- P09-067: foto é refeição nova.
- P07-071/072/078: foto e texto são um contexto só, e a quantidade escrita
  prevalece.
- P09-092/093: o rótulo prevalece.
- P10-056/060/061/062: a foto não registra ou trava.

**Hoje:** a foto é sempre relato novo, e legenda e foto vão juntas.

**Depende de:** a leitura e as porções estão congeladas para o Luan, e a trava
em "Lendo anexo…" está no iOS (outra sessão). Fica registrado como dependência;
nada muda aqui.

**Medir:** é a medição do Luan, mais a taxa de fotos que terminam em registro
no staging.

### W10 — Exercício e o déficit do dia

**Pedido:**
- P07-111/112 e P03-019/020: o exercício nunca libera comida.
- P07-100/117/121: o déficit real do dia cita o exercício.
- P09-063/080: o comentário é positivo.

**Hoje:** a regra está certa e travada (`docs/CALCULO-MPP.md` §2a/§2b/§2c). O
print de 22/10 ("Déficit de 849", com consumido 1.996, meta 1.841 e exercício
504) está coerente com o §2c, mas a tela não explica a conta.

**Muda:** o W1 mostra o déficit com a conta em palavras.

**Confirmar com o Roberto:** a regra do balanço por protocolo do §2c está
implementada desde 04/10, e a confirmação dele está pendente.

### W11 — Sem sugestão não pedida

**Pedido:** P01-050/056 e P05-020 (só sugerir a próxima refeição quando
pedirem) e P05-058/066/102 (não pedir reavaliação toda hora).

**Hoje:** o card do registro é fixo e não sugere nada, e o lembrete de
refeição é opt-in. O único texto livre depois do registro é o comentário da
C2, escrito por IA.

**Feito em 09/12/2026:** o comentário da C2 não sugere outra refeição, não diz
quanto falta no dia e não pergunta nada.
- O prompt ganhou as duas regras, com a versão `flow-education.2026-12-09.2`.
- Uma guarda recusa o texto que fizer isso (`unsolicited_suggestion`), e o
  servidor grava o texto fixo revisado.
- Golden: `audit-12-09-no-unsolicited-suggestion.test.ts`, com as frases
  exatas do P01-050 ("Solução imediata: Lanche Extra", "Quer ajustar ou
  registrar algo?"), do P05-020 ("Sugestão para o resto do dia") e do P05-018
  ("Você tem peito de frango em casa?").
- Revisão adversarial (09/12): sem bug de regex. Ela trouxe variantes que
  passavam ("À noite, repita…", "Se quiser, me chama…", "Depois do treino,
  uma refeição com proteína…") e falsos positivos ("segura a fome até o
  almoço", "caminhada depois do almoço"). A guarda foi refeita, e todos esses
  casos estão na golden.

> RC W11 — o chat livre (`mobile_flow`), que só fala quando a pessoa pergunta,
> não tem golden aqui: a resposta dele é uma chamada externa de modelo.

### Achados que a comparação trouxe além da matriz

- **Foto e texto em seguida viram dois relatos** (P07-071, P07-110, P08-023).
  Exemplo: "2 fatias" digitadas e a foto das mesmas fatias contaram 4. O app
  trata cada envio como relato novo. Plano: no servidor, juntar texto e foto do
  mesmo prato enviados em até 2 minutos num relato só, com a quantidade escrita
  prevalecendo (decisão de 16/05). Medir com o golden das 2 fatias.
- **Duas atividades na mesma mensagem** (P08-052, P08-067, P06-103, P09-017:
  "40 min de musculação e 18 min de bike"). No WhatsApp a bike sumia. No app a mensagem
  fica como pergunta, porque a gramática de treino trata atividade mista como
  não pronta (`conversation-workout-report-parity.md`). Aceitar várias
  atividades exige migration. **Desenho em 09/12/2026:**
  `docs/mobile/conversation-workout-multiple-activities.md`. Cada atividade vira
  um comando de treino próprio. A gramática (parte 1,
  `20261210000000_conversation_workout_activities_v3.sql`; 41
  verificações locais, revisão adversarial sem HIGH) já separa as três frases do grupo. A ligação com a
  entrada da conversa (parte 2,
  `20261210010000_conversation_workout_activities_wiring.sql`)
  foi escrita com as 4 decisões aceitas pelo Eduardo. No banco local, o
  P08-067 grava musculação 40 e bicicleta 18. As duas migrations foram
  aplicadas no staging em 09/12, com ok. Faltam publicar o servidor com a chave
  `MOBILE_CONVERSATION_WORKOUT_ACTIVITIES_ENABLED` e o iOS mandar o cabeçalho e
  mostrar N registros.
- **Cálculo com pendência já declarada no doc** (W13): o bloco de 14 dias para
  ganho de massa e manutenção (§2d, P06-100, P07-019, P08-079), o corte de IMC
  "menor que 25" (P05-038/039) e o déficit por fome, em que "muita fome = 400"
  foi a frase do Roberto (P07-125). Tudo depende da confirmação dele.
- **Agenda de reavaliação desligada por padrão** (P07-101, P08-055): §3a do
  doc de cálculo.
- **Dieta e treino pelo Flow já existem, mas a pessoa não alcança.** O chat livre (`mobile_flow`) monta rascunho de cardápio semanal com lista de compras e rascunho de treino para revisar no Plano (`flow-capabilities.ts:46-69`). Só que na conversa nova esse chat está só leitura (Mais → "Conversas anteriores"). A Onda A (perguntas respondidas pelo Flow com memória) devolve isso à aba Flow. O formato (perguntar hábitos antes? usar fotos?) é pergunta ao Roberto.
- **Rótulo invertido no doc de cálculo** (P07-125): o código usa muita fome 400, moderada 500, pouca fome 600 (`calc-config.ts:242-246`), como o Roberto ditou. O `docs/CALCULO-MPP.md` §1 dizia "leve 400 / médio 500 / alto 600". O texto foi corrigido nesta branch; o código não mudou.

- **Quantidade escrita dobrada (P09-016, conferido em 09/12/2026).** "8 guiozas assados na air fryer" às 21:23 virou "16 guiozas" no WhatsApp.
  - No app, um número que o paciente não escreveu já não passa: o motor confere cada contagem e cada grama contra o texto (`sanitizeExtractedItems`).
  - Sobrava um caminho para o 16: o extrator devolver o mesmo alimento duas vezes ("guiozas assados" 8 e "guioza" 8). Os dois passavam e o dia somava o dobro.
  - Corrigido nesta branch: quando o texto diz a quantidade menos vezes do que os itens que a usam, e o nome de um está contido no do outro, fica só o nome mais completo. "2 pães e 2 pães de queijo" continua com os dois.
  - Golden: `audit-12-09-text-count-not-doubled.test.ts`, com a frase exata, o 21:23 como jantar e os casos que não podem ser juntados.
  - Revisão adversarial (09/12): sem CRITICAL nem HIGH. Dois MEDIUM corrigidos com teste: um horário com o mesmo número ("às 8h", "8:30") contava como menção e salvava a duplicata; gramas ditas em kg não contavam e apagavam um item distinto ("1 kg de arroz e 1 kg de arroz integral").
  - Ficam sem fusão, do lado seguro (nada é apagado): um "um"/"uma" de outro alimento na mesma frase e nomes em "-ão/-ões". Também fica um LOW: um extrator que copia a contagem para o item vizinho troca o erro de lugar.
  - Fica de fora: a resposta real do extrator a essa frase (chamada externa) e o peso de guioza por unidade. Sem ele, o rascunho mostra 8 unidades e pede a quantidade (W3).
- **Exclusão da refeição inteira pela conversa: não é preciso.** A lixeira da C3 recusa o último alimento (`last_item`), mas a tela do registro já apaga a refeição inteira e itens escolhidos (`MealRecordDetailView`, rota `meal-records/[id]`). O app só precisa levar a pessoa até lá.

### W12 a W15

- **W12, latência e áudio:** medidos na Entrega 0 do plano de fluidez.
- **W13, cálculo:** cada fórmula ditada no grupo foi conferida com o
  `docs/CALCULO-MPP.md` no inventário. P09-053 (zerar o crédito do bloco no dia
  com refeição faltando) e P06-003 (déficit-base e excedente) estão no §2b/§2c.
- **W14, cadastro:** fica fora da conversa.
- **W15, duplicidade:** cada envio do app é idempotente. Duas mensagens com o
  mesmo alimento gravam duas vezes, por design, e o W5 cobre o caso "corrige ou
  adiciona?".

### Onda A no servidor — estado em 09/12/2026

- **W8:** feito (ver acima).
- **Perguntas da conversa respondidas pelo Flow:** ligação pronta e **desligada**. A chave `MOBILE_CONVERSATION_FLOW_AGENT_REPLIES=true` no servidor faz a pergunta digitada ou falada na aba Flow ir para o mesmo Flow do chat antigo: memória, números oficiais e rascunhos de cardápio e de treino. As ferramentas são só de leitura e de rascunho, então não registra comida nem treino. O Flow tem 70 s; se demorar, falhar ou responder vazio, a pessoa recebe a resposta curta de hoje. Mudança de escopo, época ou dono interrompe a resposta, sem cair no reserva.
- **Antes de ligar a chave no staging:**
  - **Botão do rascunho na conversa — servidor pronto, falta o iOS.** O app que pedir `X-Conversation-Turn-Drafts: 1` (junto com `X-Conversation-Turns: 1`) recebe `turn_reply` como `conversation.turn-reply.v2`: `{schema, text, draft: {id, domain} | null}`. O rascunho vem do banco, ligado à pessoa e ao turno, e só enquanto ainda pode ser revisado; vem `null` se a política clínica não permite aquele tipo de plano, se a resposta foi limitada pela política, se o Flow completo está desligado, se a resposta é fixa (saudação, correção, negação) ou se a busca passa de 3 s. Sem o cabeçalho, a resposta continua v1 byte a byte, porque o leitor atual do iOS recusa qualquer campo a mais. O histórico da conversa (journal) continua v1, sem botão: o rascunho segue na lista de rascunhos.
  - **No iOS (sessão principal):** mandar o cabeçalho em `MobileAPITransport`, aceitar a v2 em `ConversationTurnReplySelection` (`Core/FlowChat/FlowNeutralIntakeContracts.swift`) e mostrar "Revisar sugestão" no balão do Flow, abrindo o rascunho como o chat antigo já faz com `draft`.
  - Uma resposta do Flow que passe dos 70 s é abandonada, mas a função ainda pode terminar o rascunho em segundo plano.
  - Pergunta por áudio fica no histórico como "Mensagem de áudio", não pela transcrição. Era assim antes.
  - O histórico do Flow passa a juntar o chat antigo e a conversa.

## iOS — estado em 09/12/2026 (noite)

O app agora pede ao servidor cada melhoria e mostra o resultado. Com as chaves
do servidor desligadas, nada muda para quem usa: cada leitor novo só entra
quando o servidor responde no formato novo.

- **C1 — registro em três balões.** O envio pela conversa pede a apresentação
  "3" (`ConversationNeutralIntakeController`), e o diário unificado também
  (`MobileConversationHistoryRepository`). Leitor novo:
  `Core/Registration/ConversationFeedbackPresentationV3Snapshot.swift`, estrito
  como o v2 (chaves exatas, data civil, três seções na ordem, refeição com o
  mesmo número de itens do recibo). A conversa desenha registro, dia e
  educação como três balões do Flow, com o texto como veio
  (`FlowFeedbackBubbles`). O comentário da C2 aparece aqui quando existir.
- **C5 — bom dia.** `MobileFlowDailyOpeningRepository` lê
  `/conversation/daily-opening` ao abrir a conversa; o balão entra antes da
  primeira mensagem do dia (ou no fim, se ainda não há mensagem hoje). Uma
  falha de leitura mantém o balão do mesmo dia.
- **W10 — vários treinos numa mensagem.** O envio manda
  `X-Conversation-Workout-Activities: 1` e aceita
  `conversation.intake-result.v3` só com o eco. O primeiro treino confirma a
  mensagem; os outros vêm junto, cada um com seus balões. Uma atividade ainda
  não gravada segura a mensagem inteira (nada é confirmado pela metade).
- **C4 — correção pelo chat.** O envio pede `X-Conversation-Turn-Drafts` e
  `X-Conversation-Turn-Corrections`. Com a v2, o balão do Flow ganha "Revisar
  sugestão", que abre o rascunho do plano (nada é confirmado pelo chat). Com a
  v3, o app aplica a mesma regra do servidor (`ConversationChatCorrection`,
  gêmea de `chatRecordCorrectionEdit`) nas refeições de hoje e, se achar UM
  item com gramas, mostra "Trocar {item} por {novo}?" com "Aplicar". Aplicar
  abre o lápis daquele item com o nome novo já escrito; a pessoa salva.
- **C3 — lixeira por item.** O grupo da refeição pede
  `X-Conversation-Meal-Item-Removal` junto com a mudança de refeição e lê os
  grupos v5/v6. Ao lado do lápis aparece a lixeira; tirar pede confirmação e
  pode ser desfeito por 5 minutos ("Desfazer: devolver o alimento"). No último
  alimento (`last_item`) o app explica que a refeição inteira sai por
  "Desfazer registro" ou pela tela Registro.
- **W6 — textos técnicos.** Saíram "relato original preservado", "consultar
  status do original", "relato protegido", "pergunta observada no histórico",
  "confirmação factual" e parecidos; entram frases simples ("Mensagem
  guardada", "Ver se já foi registrada", "Pergunta do Flow").
- **"Adiciono ou corrijo?" (C4) — feito no app em 09/12 (branch
  `ajudante/conversa-nova`).** Decisão de desenho: a conversa grava na hora do
  envio, então o app pergunta DEPOIS que o registro novo foi gravado (ver C4,
  "No app").
- **W10 — treinos de uma mesma mensagem juntos no histórico — feito no app em
  09/12 (branch `ajudante/conversa-nova`).** O app manda
  `X-Conversation-Workout-Activities: 1` no GET do diário v3 e aceita
  `activity_group` só quando a resposta devolve `1`. O treino extra aparece
  embaixo da mensagem, sem repetir o balão do paciente. Se o extra chega numa
  página antes da mensagem, ele espera até a mensagem chegar ao rolar para
  trás; no fim do histórico ele aparece sozinho, como antes. O campo não entra
  nas âncoras de comparação do diário, então páginas com e sem o campo nunca
  divergem. Teste: `ConversationJournalActivityGroupsTests` com a fixture do
  servidor, inclusive o extra sozinho na página.
- **Testes do iOS:** suíte inteira passa, menos 2 testes que já falhavam no
  código anterior (conferido numa cópia limpa do commit 14161f05):
  `aPermanentHoldCannotBeDowngradedByAContradictoryPendingRead("day_closed")` e
  `mountedColdRefreshWaitsForOriginsBeforeItsSingleJournalRead`.
- **Servidor antigo:** se o app pedir "3" e o servidor responder "2" (sem as
  bolhas), o app lê a v2 normalmente.

## Contratos: o que muda entre servidor e app

Hoje o registro tem duas camadas:
- **o recibo selado** `registration.feedback.v3`, gravado uma vez, com os fatos: itens, totais, dia, bloco e o modelo de educação;
- **a apresentação** `conversation.feedback-presentation.v2`, que o servidor monta desses fatos a cada leitura, aplicando a política clínica atual (esconder meta, bloco ou saldo).

O app escolhe a apresentação pelo cabeçalho `X-Conversation-Feedback-Presentation` (`conversation-feedback-presentation-negotiation.ts`), e o iOS mostra o texto de cada seção como veio (`Text(verbatim:)`). Por isso dá para mudar o formato sem tocar nos números gravados, e os builds antigos continuam recebendo a v2.

### C1 — Apresentação v3 "como no WhatsApp" (serve ao W1; sem migration)

- **Negociação:** o app novo manda `X-Conversation-Feedback-Presentation: 3`. Recebe `conversation.feedback-presentation.v3`. Quem manda `2` ou nada continua igual.
- **Fonte:** o mesmo recibo `registration.feedback.v3`. Os fatos e a máscara da política clínica não mudam (o bloco de `renderHistoricalRegistrationFeedbackV3Sections` que esconde meta, saldo e bloco é reaproveitado).
- **Seções:** passam de seis para três, cada uma virando um balão do Flow, na ordem que o Roberto pediu por último (14/07 e 03/11). Cada seção leva os **fatos estruturados**, já filtrados pela política clínica, e o **texto pronto**.
  - **Fatos:** o app desenha o card a partir deles, como a Entrega 3 quer (`FlowMealCardView`, sem ler texto por prefixo).
  - **Texto:** serve ao VoiceOver e a quem ainda não tem o card nativo.
  1. `record`: "Registrei seu almoço:", depois um item por linha, por exemplo "Arroz branco, 100 g: 128 kcal · P 2,5 g · C 28 g · G 0,2 g", e o total da refeição. Fatos: `items[{name, quantity, kcal, protein_g, carbs_g, fat_g, nutrition_source}]` e `totals`. A foto revisada parcialmente mantém o aviso, em segunda pessoa.
  2. `day`: o card. "Consumido 1.407 de 1.843 kcal (76%)", "Restam 436 kcal para a meta, só alimentação" (ou "Excedente de X kcal"), "Proteína 102 de 149 g (69%)", "Exercício 467 kcal: acelera o processo, não libera comer mais", "Bloco 7.700: 3.120 de 7.700 kcal (41%)". Os fatos são os mesmos números do dia v3, e cada linha some quando a política a esconde, como hoje.
  3. `education`: o comentário, da C2; antes da C2, o texto fixo atual.
- **Datas:** o dia aparece relativo ao dia em que a pessoa lê: "hoje", "ontem", ou "sexta, 5 de dez." quando é mais antigo. A data fica nos campos estruturados, nunca no texto.
- **Emojis:** decisão em aberto (ver as perguntas). A política de linguagem do Flow não fala de emoji; o card do WhatsApp aprovado os tinha.
- **iOS:** um leitor `ConversationFeedbackPresentationV3Snapshot`, irmão do atual, e a conversa desenha cada seção como balão do Flow. Entra na Entrega 3 (transcrição única), que já troca o card de refeição.
- **Testes:**
  - golden da v3 com o card de 20/05;
  - teste que falha com data ISO, "consolidado", "No momento deste registro" ou "paciente" em qualquer seção;
  - teste de que `2` e `legacy` devolvem bytes iguais aos de hoje.

**Estado em 09/12/2026 — servidor pronto, falta o iOS.**
- **Onde está:**
  - `conversation-feedback-presentation-v3.ts`: o desenho das três bolhas.
  - `conversation-feedback-presentation-selection.ts`: guarda a escolha da requisição.
  - `route.ts`: lê o cabeçalho uma vez, na entrada.
- **Como funciona:**
  - Os serviços continuam negociando "2", com as mesmas provas e o mesmo caminho.
  - Só no fim de `readHistorical` a v2 já provada vira v3: mesmo `original`, mesma `current_policy`, mesma `provenance`.
  - As rotas que negociam a apresentação (comando e resposta de refeição, intake, treino) devolvem `X-Conversation-Feedback-Presentation: 3`.
  - O diário unificado (`version=3`) e a conclusão de treino pedem "2" fixo. Com o cabeçalho "3", eles também devolvem o corpo em v3, mas sem ecoar o cabeçalho. O leitor atual do diário no iOS só aceita v1 e v2, então o app só pode mandar "3" nessas rotas depois de ter o leitor v3.
  - Quem manda "2", nada ou outro valor recebe os bytes de antes; os testes da v2 e as fixtures byte a byte passam sem mudança.
- **A máscara clínica** é a mesma função da v2 (`maskHistoricalRegistrationFeedbackV3`). Texto e fatos saem do recibo já mascarado.
- **Exercício:** a frase aprovada em 20/05, "acelera o processo, não libera comer mais", só sai em dia de recomposição sem restrição clínica e com o bloco visível. Sob pausa, em ganho de massa, em manutenção ou com o bloco escondido, sai a frase neutra da v2: "Esse gasto não aumenta a comida disponível" (CALCULO-MPP §2c).
- **Comentário:** é o texto revisado do catálogo v1. A única frase que dizia "dias consolidados" é reescrita na v3 para "conta os dias já fechados". O recibo selado não muda.
- **O dia de referência** é a data local da pessoa no momento da leitura (`viewer_date`; se o fuso gravado for inválido, usa UTC). Um registro de outro ano mostra o ano.
- **Para o iOS:** o texto é congelado na leitura. Se o app guardar a página, deve redesenhar "hoje" e "ontem" a partir de `viewer_date` e `original.local_date`.
- O texto nunca tem data ISO, "consolidado", "No momento deste registro" nem "paciente".
- **Respostas provisórias nossas, não do Roberto:** a ordem registro → card → comentário e nada de emoji no texto. Se ele quiser emoji, o app pode desenhá-los a partir dos fatos, sem mudar o servidor.
- **Testes:** `conversation-feedback-presentation-v3.test.ts` tem:
  - o golden do card de 20/05;
  - o padrão proibido testado em 8 cenários e nos 20 recibos reais do iOS;
  - a frase do exercício nos casos de pausa, ganho de massa, manutenção e bloco escondido;
  - as seis chaves `hide`;
  - a pausa;
  - a negociação.
- **Revisão adversarial:** feita. Achou 1 HIGH (a frase do exercício saía sob pausa e fora da recomposição), 1 MEDIUM ("consolidados" no comentário real) e 4 LOW (eco do cabeçalho no diário, plural e casas decimais da quantidade, data de outro ano sem o ano, fuso inválido). Cinco foram corrigidos no código nesta mudança, cada um com teste; o eco do cabeçalho no diário ficou documentado acima.

  A rota e o serviço também têm testes: v3 só com "3", e a mesma prova que a v2.
- **Falta no iOS (Entrega 3, sessão principal):**
  - mandar "3";
  - um leitor `ConversationFeedbackPresentationV3Snapshot`;
  - desenhar as três seções como balões, com o card a partir de `facts`.

### C2 — Comentário de educação feito por IA (serve ao W2; precisa de migration)

- **Por que precisa de migration:** o comentário da IA tem de ser gravado uma vez. Reler o histórico não pode chamar a IA de novo nem mudar o texto. O recibo v3 é selado e não ganha campo novo.
- **Tabela nova, privada** (`registration_education_v2`): chave canônica do recibo `(user_id, origin, registration_id)`, texto, `catalog_version: 'registration.education.v2'`, `source: 'model' | 'reviewed_template'`, modelo, versão do prompt e resultado dos guardas. Primeiro a gravar vence, como os recibos.
- **Geração:** depois do commit do registro, com prazo de 8 s.
  - Usa um gerador novo do motor, baseado em `educational-comment.ts` mas sem "Dr. Roberto/Método MPP": a política do Flow proíbe os dois.
  - Entram as frases curadas do Roberto, os guardas de alimento inexistente e de moralização, a variação entre refeições e o tom de exercício sempre positivo.
  - Se falhar, passar do prazo ou o guarda recusar, grava o texto fixo atual com `source: 'reviewed_template'`.
- **Leitura:** a apresentação v3 usa o texto gravado. Sem registro gravado (refeições antigas), usa o fixo.
- **iOS:** nada além da C1. Na v3 o comentário é texto de seção como os outros; a validação byte a byte do catálogo v1 fica só no leitor v2.
- **Autorização:** migration no staging só com o ok do Eduardo nomeando o alvo.

**Estado em 09/12/2026 (noite): migration APLICADA no staging; chave ainda desligada no preview.**

- **Aplicação no staging** (ok do Eduardo nomeando `xitugspwfxkcluxvrdeg`, 09/12 noite): pré-checagem só de leitura (tabela `private.mobile_registration_feedback_v3` com a chave primária esperada, 199 linhas; nada da C2 existia), ensaio da migration exata com rollback, aplicação numa transação com o registro em `supabase_migrations.schema_migrations`. Conferência: tabela com RLS e vazia; as três funções existem; só `service_role` executa (`anon` e `authenticated` não). Sem `db push`.
- A chave `MOBILE_REGISTRATION_EDUCATION_V2_ENABLED` entra no próximo preview.

Antes: gerador, migration e servidor prontos no repositório.

- **Gerador** (`packages/agent/src/flow-registration-education.ts`, commit e3290922 e revisão do mesmo dia): pedido sem persona e sem método.
  - Guardas, em ordem: vazio, tamanho (700), formatação (lista, emoji, mais de 2 parágrafos, caractere de controle), método ou persona, moralização, frase pronta ("refeição prática"), "aquele item".
  - Na refeição: alimento citado que não está nela (léxico de ~80 alimentos comuns; "sem bacon" é permitido) e comentário que não nomeia nenhum alimento.
  - No treino: pedir mais carga, tempo ou "da próxima", em português e inglês. "Aumentar a massa muscular" passa.
  - Os nomes digitados pela pessoa vão ao modelo entre aspas, numa linha, sem controles e com até 80 caracteres, marcados como dados.
  - Golden `audit-12-09-flow-registration-education.test.ts` (24): os textos reprovados no grupo (P08-074, P08-076, P08-077, P09-054, P09-055, P09-063) são recusados com a frase exata; P09-057 e a farofa passam.
- **Migration** `20261209230000_registration_education_v2.sql` (commit 14b01c0c; teste SQL 20/20 no Postgres local): tabela privada imutável, ligada ao recibo v3 com cascade; `record_` (primeiro vence; texto do modelo com orientação pausada é recusado), `read_` e `read_recent_` (3 últimos), só `service_role`.
- **Servidor** (`apps/admin/src/lib/mobile-api/registration-education-v2.ts`), só no caminho v3 do `readHistorical`:
  - Chave `MOBILE_REGISTRATION_EDUCATION_V2_ENABLED=true` e `OPENROUTER_API_KEY`. Desligada, a v3 e a v2 ficam idênticas byte a byte (suíte inteira sem mudança).
  - Gera só a resposta ao próprio registro: commit há até 2 min, registro de hoje, no máximo uma geração por requisição. Releituras e o diário só leem o texto gravado; sem ele, mostram o texto fixo.
  - Pausa clínica ou política que esconde a educação: não lê nem gera, e a v3 nunca põe o texto do modelo por cima do texto da pausa.
  - Falha passageira (prazo, provedor, resposta vazia) não é gravada. Recusa de guarda é gravada como `reviewed_template`, e esse registro fica com o texto fixo para sempre.
  - Testes `registration-education-v2.test.ts` (21).
- **Revisão adversarial (09/12):** sem CRITICAL. Os dois HIGH foram corrigidos na mesma mudança:
  - geração em série no diário;
  - guarda de alimento ausente limitada a 12 palavras.
  Também corrigidos: injeção pelo nome do alimento, falha passageira congelada, laço de geração sem gravação (caractere de controle), guardas de treino só em português ou largas demais, e "ovo" não contar como alimento nomeado.
- **Custos declarados:**
  - O primeiro registro de cada refeição espera a IA (até 8 s) antes de responder. Desde 14/12 há uma chave que tira essa espera (`MOBILE_FLOW_FAST_EDUCATION_AFTER_REPLY`, desligada por padrão; ver `flow-fluidez-servidor.md`).
  - Na ativação, os registros feitos antes continuam com o texto fixo.
  - Uma política que muda durante os 8 s pode deixar passar um texto do modelo uma vez (janela aceita).
  - O léxico não cobre todo alimento: um alimento fora dele, sugerido pelo modelo, passa.
- **Para ligar no staging:**
  1. ok do Eduardo para aplicar a migration em `xitugspwfxkcluxvrdeg`;
  2. deployment de preview com a chave.
  O app só mostra o texto quando ler a v3 (C1 do iOS).

### C3 — Excluir item e registrar sem confirmar (serve ao W4)

- **Excluir item:** a edição ligada que já existe (`conversation-meal-edit-*`) não exclui. O `save` troca UM registro (`record_id`) por 1 a 30 itens, e não existe "salvar sem o item". Existe `DELETE /api/mobile/v1/meal-records/{id}` com `item_ids` (a tela de Alimentação do iOS usa), mas ele apaga `meal_logs` fora do histórico de edição da conversa. A edição ligada chama `mutate_mobile_confirmed_meal` com `PATCH` e grava antes e depois para o desfazer (`20261104060639_conversation_meal_direct_edit_undo.sql`); um item apagado por fora pode quebrar esse desfazer e o card. Por isso a lixeira na conversa precisa de um tipo novo na edição ligada (`remove`, chamando a mesma função com `DELETE` e gravando a auditoria), e isso é migration: precisa do ok do Eduardo. É o mesmo tipo que tiraria "retirar um item" da C4 do lápis. (Conferido no código em 09/12/2026; a versão anterior deste item estava errada.)

**Estado em 09/12/2026: migration aplicada no staging; servidor pronto e desligado; falta o iOS.**

- **Aplicação no staging (09/12/2026, ok do Eduardo nomeando `xitugspwfxkcluxvrdeg`):**
  1. Pré-checagem só de leitura: a última migration registrada era `20261208120000`, as dependências existiam e a função nova não existia.
  2. As 11 funções das quais a nova depende tinham o mesmo md5 no staging e no Postgres local onde a migration foi testada.
  3. Ensaio da migration exata com rollback: passou, sem deixar efeito.
  4. Aplicação pela API de gerenciamento, com o registro em `supabase_migrations.schema_migrations` na mesma transação. Não foi usado `db push` nem reparo de histórico.
  5. Conferência:
     - a função existe e só `service_role` executa;
     - a regra dos tipos aceita `remove` e `undo_remove`;
     - o leitor do painel e a função nova têm o mesmo md5 do teste local;
     - as funções vizinhas não mudaram;
     - nenhum dado foi alterado (167 operações de edição antes e depois).
  - As chaves `MOBILE_CONVERSATION_MEAL_PLACEMENT_ENABLED`/`MOBILE_CONVERSATION_MEAL_ITEM_REMOVAL_ENABLED` não foram mexidas, e o código TS ainda não está em nenhum deployment.

- **Migration (só no repositório):** `supabase/migrations/20261209200000_conversation_meal_item_removal.sql`.
  - Acrescenta os tipos `remove` e `undo_remove` à edição ligada.
  - Cria `public.apply_conversation_meal_item_removal`, que só o backend pode chamar.
  - Apagar usa o mesmo DELETE do C11 (`mutate_mobile_confirmed_meal`), com a conferência do estado completo e a soma oficial do dia.
  - O desfazer devolve a linha exata, com todas as colunas e um novo id, em até 5 minutos.
  - Tudo fica na trilha auditada: ids, operações e a cabeça da edição.
- **O que fica de fora:**
  - O último alimento não sai por aqui (`last_item`); a refeição inteira continua saindo só pelo desfazer do registro.
  - Dia fechado, outro dia, estado velho na tela e revisão desatualizada são recusados sem efeito.
  - Os diários continuam lendo só os tipos antigos, como na placement: a exclusão aparece no grupo atual, não no histórico do fio.
  - O painel de nutrição passa a seguir o desfazer da exclusão, então o alimento devolvido mantém a unidade ("1 scoop").
- **Contrato (desligado):**
  - O cliente precisa mandar `X-Conversation-Meal-Placement: 1` e `X-Conversation-Meal-Item-Removal: 1`, e as chaves `MOBILE_CONVERSATION_MEAL_PLACEMENT_ENABLED` e `MOBILE_CONVERSATION_MEAL_ITEM_REMOVAL_ENABLED` precisam estar `true`.
  - O grupo vem como `conversation.meal-group.v5` (relato) ou `v6` (esclarecimento), com as ações `remove_item` e `undo_remove`.
  - Os recibos são `item_removed` e `item_remove_undone`.
  - Sem isso, `remove` e `undo_remove` respondem 503 `conversation_meal_item_removal_unavailable`.
  - Um cliente que não conhece a exclusão recebe 503 no grupo cuja última operação foi uma exclusão: é o mesmo comportamento da placement.
- **Verificação:**
  - Postgres local descartável com as 341 migrations anteriores mais esta.
  - `supabase/tests/conversation_meal_item_removal_units.sql`: 6 verificações, no cenário leite 200 mL + whey 1 scoop. A exclusão vale já na revisão 0, e depois do desfazer o whey volta a "1 scoop".
  - `supabase/tests/conversation_meal_item_removal.sql`: 41 verificações, cobrindo recusas sem efeito, soma do dia, metas e exercício intactos, replay, desfazer exato, prazo, dia fechado, permissões, reset e exclusão de conta.
  - Acrescentadas em 09/12, depois da aplicação no staging (só testes, a função não mudou):
    - refeição levada para ontem: recusa;
    - troca de tipo antes da exclusão: o desfazer devolve o alimento como jantar, e a troca anterior não se desfaz mais;
    - correção de quantidade depois da exclusão: fecha o desfazer;
    - mudança feita fora da conversa: fecha o desfazer sem sobrescrever.
  - Os testes SQL vizinhos (edição, desfazer, placement, diários, painel de unidades, revisão de foto) continuam passando.
  - TS: `conversation-meal-item-removal.test.ts` com 13 testes; suíte do servidor do app com 7.997 testes passando.
- **Revisão adversarial (09/12/2026):** sem CRITICAL nem HIGH.
  - Corrigido na mesma entrega: o painel perdia a unidade do alimento devolvido (MEDIUM).
  - Corrigido na mesma entrega: o teste de reset conferia a entrada errada (LOW).
- **Pendências declaradas:**
  - Publicar o servidor (preview do BFF) e ligar a chave exigem o ok do Eduardo.
  - Cliente antigo (por exemplo, o build 1.0 (4), que manda o cabeçalho de placement mas não o de exclusão) recebe 503 no grupo cuja última operação foi exclusão ou desfazer da exclusão, até a próxima edição.
  - Desligar `MOBILE_CONVERSATION_MEAL_ITEM_REMOVAL_ENABLED` como rollback deixa esses grupos e as reconciliações em andamento em 503 para todos. É o mesmo risco da placement; está no runbook `docs/runbook/flow-paridade-chaves.md` (09/12/2026).
  - Último alimento: com [A, B], excluir A deixa B sem saída pela conversa. B não sai pela exclusão (`last_item`) nem pelo desfazer do registro, que exige a revisão 0. A saída é a tela do registro, que já apaga a refeição inteira; o iOS precisa levar a pessoa até lá quando vier `last_item`.
  - O histórico do fio não mostra a exclusão nem o desfazer depois de reabrir o app; os cartões de edições anteriores mantêm os totais antigos.
  - Falta teste SQL da meia-noite caindo entre excluir e desfazer. A função lê `clock_timestamp()`, que um teste SQL não controla sem libfaketime no Postgres; o dia já passado está coberto pela refeição levada para ontem, que passa pela mesma comparação de data.
  - A lixeira por item no iOS (pastas FlowChat e Networking, de outra sessão).
  - "Retirar um item" pela correção do chat (C4) pode usar este mesmo tipo.
- **Excluir a refeição inteira (decidido em 09/12/2026): fica na tela do registro.** A conversa só a desfaz nos 5 minutos do registro. Depois disso, a tela do registro (`MealRecordDetailView`, rota `meal-records/[id]`) já apaga a refeição inteira ou itens escolhidos pela mesma função do banco. Uma operação nova na conversa duplicaria isso.
- **Sem confirmar:** depende do W3. Com estimativa no lugar do bloqueio, a proposta "Ainda não calculado" deixa de aparecer no caminho comum. Não muda contrato.

### C4 — Correção pelo chat aplicada ao item (serve ao W5)

- O roteador já devolve `correction_request` (esta branch).
- O passo seguinte é uma resposta `conversation.correction-proposal.v1`: a refeição do dia, o item escolhido, o antes e o depois.
- O app mostra isso como um balão com "Aplicar". O toque chama a mesma edição ligada.
- Na dúvida entre adicionar e corrigir, o balão pergunta "Adiciono ou corrijo?", o modelo aprovado em 18/05.

**Estado em 09/12/2026: servidor pronto e desligado; falta o iOS.**

- **O que o servidor entrega:** a troca de UM alimento por outro que a frase pediu, não o item já escolhido. Quem tem as refeições do dia é o app; o servidor não lê refeições para isso.
- **Contrato:** com os cabeçalhos `X-Conversation-Turns`, `X-Conversation-Turn-Drafts` e `X-Conversation-Turn-Corrections` (os três com `1`) e `MOBILE_CONVERSATION_CORRECTION_PROPOSALS=true` no servidor, o `turn_reply` vira `conversation.turn-reply.v3` `{schema, text, draft, correction}`. `correction` é `conversation.correction-proposal.v1` `{kind:'replace', from, to, meal_type}` ou null. Sem o cabeçalho novo, v2 e v1 continuam iguais byte a byte. O `text` continua o da correção (o lápis).
- **De onde sai:** só quando o motivo é `correction_request` e a resposta não foi trocada pela restrita da política clínica. As palavras vêm da linha de entrada do turno em `messages` (dono, `mobile_flow`, `direction='in'`), lidas em até 3 s; qualquer falha dá `correction: null`.
- **O que vira proposta (`parseChatRecordCorrection`, em `@mpp/agent/chat-record-correction`):** só trocas — "Digo, salame por calabresa", "Subistitua o pepperoni por calabresa no jantar, por favor…" (lê só a primeira oração), "troca o arroz por batata no almoço", "Não é achocolatado quente, é leite com whey". Ficam com o lápis: retirar um item ou a refeição (a edição do lápis não apaga um item só), "quis dizer X" ou "registrei errado, foi X" (sem o alimento de antes), quantidade e preparo ("não era frito, era grelhado"). Depois da revisão adversarial também ficam: outro dia ("no jantar de ontem", dia da semana, data), dois pedidos na mesma frase, número ou unidade no nome ("por 150g de batata doce"), "por" em outro sentido ("um pão por dia", "por cima", "pelo menos") e "não é X e Y, é Z" (o "e" é conectivo). O que vem depois da vírgula é comentário e sai do nome ("por calabresa, estava escrito errado").
- **O que o app faz (`chatRecordCorrectionEdit`, a regra escrita e testada no servidor):** entre as refeições de HOJE (só a do `meal_type`, se a frase disse) procura o item cujo nome começa por uma palavra de `from` e contém todas elas, plural ou não ("ovo" acha "ovos mexidos"; "queijo" não acha "pão de queijo"; "leite" não acha "café com leite"). Se for exatamente um, com gramas, mostra "Trocar {item} por {to}?" com "Aplicar", que manda a edição do lápis: `save` desse `record_id` com `[{food_name: to, quantity_g: a mesma}]`. Só esse registro muda; os outros itens da refeição não são recalculados.
- **Golden (`audit-12-09-chat-record-correction-proposal.test.ts` e o teste da rota):** em 16/07, "Subistitua o pepperoni…" não acha item (o registro dizia "salame fatiado"), então não há botão; "Digo, salame por calabresa" troca só o salame fatiado de 60 g. Com o salame de 202 kcal saindo e a calabresa de 60 g entrando (cerca de 186 kcal pela tabela), o dia iria de 1.629 para cerca de 1.613 kcal.
- **Revisão adversarial (09/12):** 3 HIGH (outro dia, resto da frase no nome, "e" conectivo) e 4 MEDIUM (quantidade, item composto, "por" em outro sentido, áudio) corrigidos com teste; o áudio foi resolvido depois, no mesmo dia (abaixo); os LOW "troque" e "café" como bebida também. Dono, privacidade, compatibilidade e política clínica conferidos sem achado.
- **Pendências:**
  - o kcal da calabresa sai da busca de alimentos da edição ligada, já testada; o 1.613 não é conferido em teste porque depende da base de alimentos;
  - **áudio sem legenda (resolvido em 09/12/2026):** a linha de entrada guarda "Mensagem de áudio". Agora a proposta lê a transcrição do próprio áudio, sem migration:
    - o turno aponta a entrada (`read_conversation_intake`, que já recusa época invalidada, conta inativa e hash diferente);
    - o hash da entrada é refeito no servidor;
    - o áudio é lido em `media_assets` pelo dono e pelo id;
    - só vale um áudio processado, sem legenda e sem contexto escrito, a mesma regra em que o roteador usa a transcrição como fala da pessoa;
    - qualquer falha ou atraso além de 3 s dá `correction: null`.
    - Testes: `conversation-turn-spoken-correction.test.ts` (14) e o bloco C4 da rota (+7).
    - > RC C4 — o grupo não tem print de correção falada; o teste usa a frase digitada do 16/07 dita num áudio (variante, pendência da audit 2026-12-09).
    - Revisão adversarial (09/12): sem CRITICAL nem HIGH; dono e privacidade conferidos.
    - MEDIUM-LOW aceito: o roteador lê o contexto capturado na hora do turno, e a proposta lê o áudio ao vivo. Hoje nenhuma rotina reescreve a transcrição; a retenção só a apaga, e então não há proposta. Se a transcrição passar a ser refeita, comparar o `processing_hash` capturado.
  - **"Adiciono ou corrijo?" (regra pronta em 09/12/2026, sem migration; falta o iOS):** `mealAddOrCorrectQuestion` em `@mpp/agent/meal-add-or-correct`, a regra que o app aplica com as refeições de hoje, como a da troca.
    - Pergunta quando o relato novo é da mesma refeição (café, almoço, lanche, jantar, ceia) que já tem itens registrados há até 2 horas: "Você já registrou um almoço há pouco (salada). Este é mais um almoço ou corrige o que registrei antes? Corrigir apaga salada e fica só este."
    - "Adicionar" confirma o relato como sempre. "Corrigir" apaga os itens anteriores dessa refeição dentro da janela pelo DELETE da tela do registro (1 a 30 itens) e só depois confirma o relato; se apagar falhar, nada é confirmado.
    - Fora: outra refeição, sem tipo, "outro", item mais antigo que 2 horas ou registrado "no futuro", mais de 30 itens.
    - Golden `audit-12-09-meal-add-or-correct.test.ts` (7), do print P07-092 de 18/05 (salada e depois arroz, feijão, bife e cebola às 12h37), sem o "Heads up" do print.
    - > RC P07-092 — a hora da salada não está no print (o teste usa 12h15); responder "adiciona"/"corrige" digitando NÃO coberta (pendência da audit 2026-12-09).
    - Apagar pela tela do registro fica fora da trilha da conversa: fecha o desfazer da edição ligada daquela refeição, como qualquer mudança feita fora (já testado na C3).
    - **No app (09/12/2026, branch `ajudante/conversa-nova`).** A conversa grava no envio (não há passo de confirmar), então a pergunta vem DEPOIS de gravar:
      - Gêmeo Swift da regra: `ConversationMealAddOrCorrect` (`Core/FlowChat`), travado pelos mesmos 7 casos do golden em `ConversationMealAddOrCorrectTests`.
      - Vale só para refeição registrada nesta sessão do app, no dia de hoje. O app lê (só leitura) a refeição atual dos registros anteriores da mesma refeição e do mesmo dia que a conversa conhece, e usa a hora em que cada um foi gravado (`committed_at`). O "agora" é a hora em que o registro novo foi gravado.
      - O balão do Flow mostra o texto da regra, com dois botões: "Somar" e "Era correção".
      - "Somar" só fecha a pergunta. Não grava nada. A escolha fica na memória da tela; numa nova sessão a pergunta não volta.
      - "Era correção" apaga os itens ANTERIORES por um caminho que o app já tem, sempre com confirmação:
        - se há UM registro anterior envolvido, ele ainda pode ser desfeito pela conversa (o servidor deixa por alguns minutos, e o editor está livre) e todos os itens dele estão na lista, o app pede confirmação e usa o "Desfazer registro" da própria conversa. A pergunta só some quando o desfazer acontece de verdade; se ele for recusado, a pergunta continua na tela;
        - senão (dois ou mais registros, tempo passado, editor ocupado, registro com item de outra refeição), abre a tela Registro do primeiro item, e a exclusão de lá (1 a 30 itens, com a confirmação dela) faz o resto.
      - A pergunta acompanha a mensagem: quando o histórico passa a mostrar a mensagem desta sessão, a pergunta aparece embaixo dela.
      - Nada é apagado sem o toque e a confirmação da pessoa, e nada é reenviado.
      - > RC P07-092 — responder "adiciona"/"corrige" digitando continua NÃO coberto no app (pendência da audit 2026-12-09).
  - retirar um item pelo chat precisa de uma operação nova na edição ligada;
  - iOS: mandar o cabeçalho, aceitar v3, aplicar a regra e mostrar o balão com "Aplicar".
  - BFF: com o build da árvore, falham só os 7 certificados de módulo que já falhavam e o teste do grafo social da Jornada (a rota de ranking carrega 106 arquivos, o teste espera 105). Este último já falhava no commit anterior à C5 (976fb6c0), conferido com build; não foi regravado. A contagem de rotas do teste de esclarecimento de treino quebrou com a rota do bom dia (C5) e foi corrigida aqui, como família aditiva.

### C5 — Bom dia do Flow (serve ao W7)

- **Servidor:** um texto `conversation.daily-opening.v1`, montado do snapshot fechado de ontem (nunca recalculado) e de `user_progress`: balanço de ontem, bloco (7.700 kcal ≈ 1 kg) e uma frase de incentivo curada. Uma vez por dia, gravado para não repetir. Dia sem registro não credita (§3).
- **App:** o primeiro balão da conversa do dia. A notificação é opcional, como o lembrete de refeição (opt-in).

**Estado em 09/12/2026: servidor pronto e desligado; falta o iOS.**

- **Rota:** `GET /api/mobile/v1/conversation/daily-opening`, também publicada pelo BFF. Fica atrás de `MOBILE_CONVERSATION_DAILY_OPENING_ENABLED=true`. Desligada, responde `{ daily_opening: null }` e não lê nada.
- **Resposta:** `{ daily_opening: conversation.daily-opening.v1 | null }`, com `text` (as linhas do balão) e `facts`:
  - `yesterday`: `local_date`, `verdict` e `kcal`;
  - `today`: as metas;
  - `block`: `current_kcal`, `percentage`, `completed_blocks`, `completed_yesterday`;
  - `incentive_id`.

  Uma falha nunca bloqueia a conversa: a rota responde `null`.
- **Montagem:** `packages/agent/src/daily-opening.ts` é puro. Saudação pela hora local, a linha de ontem, as metas de hoje, o convite para a primeira refeição, o anúncio do bloco completado, o progresso no bloco de 7.700 e uma frase de incentivo curada, que varia por dia. A regra de cada caso de ontem está no `docs/CALCULO-MPP.md` §2b, "Bom dia do Flow".
- **Ordem no servidor:**
  1. Fecha os dias abertos como o `GET /today` faz (fechamento sob demanda do staging, §3a).
  2. Lê o snapshot fechado de ontem, o `user_progress`, o perfil, o evento `bloco7700.block_completed` e as metas de hoje.
  3. Grava uma mensagem do Flow por dia local em `messages`: `provider_message_id` = `mobile_flow/<pessoa>/daily-opening/<data>/assistant`, `agent_stage 'daily_opening'`, com os dados de montagem no `raw_payload`.
- **Quando não grava:**
  - ontem ainda aberto: antes das 5h responde `null`, depois responde sem gravar, para que o fechamento ainda apareça no mesmo dia;
  - o protocolo mudou desde o fechamento de ontem: o número de ontem fica de fora.
- **Política clínica:**
  - pausa, avaliação incompleta e cada `hide` escondem o número correspondente;
  - sob pausa sobram só a saudação e o convite;
  - uma releitura com a política mais restrita que a da gravação remonta o texto com menos.
- **Testes:**
  - golden `audit-12-09-daily-opening.test.ts`, 19 casos: P07-095 com 897, bloco 5.100/7.700, P07-057, Erika, dia incompleto, sub-registro completo (+500) e não completo (0), treino sem gasto, recomposição sem meta, Paulo 542, 19/05 do §2b, P06-010, P06-024, bloco completado, pausa, ganho de massa, saudação;
  - serviço e rota: 22 casos.
- **Revisão adversarial:** achou 3 HIGH, 3 MEDIUM e 3 LOW.
  - **HIGH, corrigidos:**
    - gravava "ontem aberto" depois das 5h e congelava o dia: agora fecha antes e nunca grava com ontem aberto;
    - a releitura ignorava uma pausa ligada depois: agora remonta;
    - a regra do excedente acima de 100 kcal contradizia o §2b: é a regra do bom dia do WhatsApp, agora escrita no §2b e travada com o 19/05.
  - **MEDIUM:**
    - treino sem gasto não é mais "sem registro";
    - o sub-registro de dia completo diz o +500;
    - com a troca de protocolo o número não sai.
  - **LOW:**
    - a espera das 5h usa o veredito real;
    - meta nula na recomposição não vira número;
    - `request_id` gravado.
- **Pendências desta entrega:**
  - **Histórico do modelo:** a mensagem gravada entra no histórico do Flow com os números. Se a pausa for ligada depois no mesmo dia, o modelo ainda lê esses números no histórico; a resposta da rota já os esconde.
  - **Registros de 0 kcal:** uma refeição ou um treino de 0 kcal sem outro registro aparece como "não teve registro". O fechamento conta como atividade.
  - **Troca do nível de déficit:** se o nível muda (500 para 600) no mesmo protocolo depois do fechamento, o déficit real dito usa o nível novo. O snapshot não guarda o crédito do dia (§3).
  - **Hora da gravação:** a mensagem é gravada na hora em que a pessoa abre o app. Se ela já conversou antes, o balão aparece depois dessas mensagens no histórico. O iOS deve mostrá-lo no começo do dia.
  - **Certificados do bundle do BFF:** 7 testes de `apps/mobile-bff/src/source-surface.test.ts` já falhavam antes da C1 (build de `f59707cf`), por divergência de módulos compilados vindos de commits anteriores. A C1 e a C5 não acrescentaram falha: só ajustei as contagens da rota nova e o hash da fonte de `conversation-workout-command-service.ts`, que a C1 mudou. Regravar os certificados de módulo precisa de revisão própria.
- **Falta no iOS:**
  - chamar a rota ao abrir a conversa;
  - mostrar o texto como o primeiro balão do Flow no dia;
  - a notificação opcional;
  - ligar a chave no preview só com o ok do Eduardo.

## Fora da conversa: cadastro, protocolo, fotos, reavaliação, conta

Os 167 itens que não são da conversa caem em 11 grupos. A maior parte já está no app e travada por teste no `docs/CALCULO-MPP.md` (§8 e §10). O que falta é confirmar, medir e decidir.

| Grupo | Itens | Já atende | Muda | Decisão pendente |
|---|---:|---|---|---|
| Cadastro: telas, perguntas e conta | 49 | Formulário sem IA, com botões, níveis com frequência e resumo antes de salvar | Conferir as perguntas de água e de organização alimentar: o Roberto disse que saíram (P04-039, P07-041), mas o app ainda as exige (`OnboardingFlowModel.swift:17-35`). Textos técnicos (Entrega 1) | Manter ou tirar essas duas perguntas |
| Protocolo, faixas e metas (regra E) | 57 | Quase tudo no servidor (`decideSignupEligibility`), travado por teste | Confirmar se a tela de objetivo já usa a conferência de elegibilidade | Regra E (§10j/k): margens de borda; primeira meta de IMC em 5 ou 10 pontos |
| Fotos do corpo e % de gordura | 19 | Média única das 3 fotos, consentimento, exige as 3 | Medir a leitura (Luan); confirmar se está ligado no build (§10s diz desligado, o grupo diz liberado no 1.0(7)) | Média das 3 leituras ou o menor valor da faixa (P08-014, P06-075) |
| Peso, medidas, projeção da meta | 4 | Peso e Bloco 7.700 | Projeção da data da meta (servidor, app e doc) | Base da projeção e onde mostrar |
| Reavaliação 14/15 dias | 20 | Formulário, 3 fotos novas, atividade confirmada | Ligar a agenda quinzenal no staging (§3a) e o runtime `.currentV1`; reproduzir "pede as fotos de novo" (P09-060) | Fome só na recomposição (P09-023; o cadastro exige para todos) |
| Treino prescrito, dieta e plano | 7 | Aba Plano lê e importa; o Flow monta rascunhos (ver acima) | Levar o chat livre para a aba Flow (Onda A) | Como o Flow deve montar (perguntar hábitos antes?) |
| Lembretes | 2 | Lembretes locais, push opt-in, água | Nada | — |
| Apple Saúde | 4 | Não existe | Projeto novo, se aprovado | Em backlog desde 05/10: mudou? |
| Conta, assinatura e ajuda | 5 | Assinatura e recuperação de senha no código | Conferir o e-mail de recuperação de ponta a ponta; "reportar problema" não existe | Incluir "reportar problema"? |
| Gamificação e painel | 0 | — | — | — |

O detalhe por grupo, com os IDs e como medir, está em `~/Library/Caches/performe-qa/whatsapp-inventario/_FORA-DO-FLOW-PLANO.md`.

## Sequência única: o plano de fluidez e a paridade juntos

O plano de fluidez (Entregas 0 a 5) cuida de velocidade, visual e navegação. A paridade (W1 a W15) cuida do que o Flow diz e faz. As ondas abaixo juntam as duas, na ordem em que uma destrava a outra. Cada onda termina num build que o Roberto consegue usar, ou numa mudança só de servidor que ele já sente no build atual.

| Onda | O que entra | Onde | Destrava | Depende de |
|---|---|---|---|---|
| **A — Servidor, sem build** | Correções desta branch (aviso em 2ª pessoa, correção que não soma) · W8 (tipo de refeição sem perguntar: janela global também no texto) · **perguntas na aba Flow respondidas pelo Flow com memória** (`not_reported/question` → `processAuthenticatedMessage`, `mobile_flow`) · ganhos de servidor da Entrega 1 | servidor | o Roberto sente no build atual: menos "não registrado", respostas que lembram a conversa | ok do Eduardo para o deploy de preview |
| **B — Build 1: linguagem e datas** | Entrega 1 do app (FlowCopy, datas legíveis, envio não cancela ao trocar de aba) com os **20 textos técnicos** levantados (W6) · cadastro: conferir as perguntas de água e de organização alimentar | iOS | conversa sem jargão | sessão principal (arquivos `Features/FlowChat`) |
| **C — Fluidez** | Entregas 2 e 2B (grupo A) | iOS + servidor | foto em 7–10 s, texto em 4–6 s | — |
| **D — Build 2: a conversa do WhatsApp** | Entrega 3 (transcrição única, card nativo, faixa "Hoje") **feita sobre a C1** (apresentação v3: registro → card → educação, itens abertos, sem data ISO) · **C3**: lixeira por item no registro da conversa (W4) · lápis no treino registrado | servidor + iOS | o pedido de 03/11: depois de cada registro, itens, % do dia, bloco e comentário | protótipo aprovado (Entrega 0); respostas do Roberto sobre emojis e ordem dos balões |
| **E — Comentário educativo por IA** | **C2** (W2): gerador do Flow com as regras do Roberto, gravado uma vez, texto fixo como reserva | servidor (migration) | o "deixar a IA livre" de 30/10 | Onda D (o leitor v3 mostra o texto); ok do Eduardo para a migration no staging |
| **F — Estimar em vez de bloquear** | **W3** com a Entrega 5: alimento não reconhecido e porção faltante viram estimativa ajustável · registrar sem confirmação no caminho comum (W4) | motor + servidor + cálculo (doc) | o fim de "Este envio não registrou consumo" | medição do Luan; regra no `docs/CALCULO-MPP.md` com teste |
| **G — Conversa completa** | **C4** correção aplicada ao item ("Adiciono ou corrijo?") · **C5** bom dia com o balanço de ontem e o bloco · foto e texto do mesmo prato num relato só · duas atividades numa mensagem (migration) · Entrega 4 (menu "Mais" some; peso e histórico na Jornada; Alimentação com lápis/lixeira) | servidor + iOS | paridade com o WhatsApp em correção, bom dia e foto | Ondas D e F; ok para as migrations |

**O que não espera nenhuma onda** (decisões e conferências que podem andar já):
- as perguntas ao Roberto (seção seguinte);
- ligar a agenda de reavaliação de 14 dias no staging (interruptor, não cálculo; ok do Eduardo);
- conferir se as fotos do corpo e a reavaliação estão ligadas no build atual (os documentos divergem);
- conferir o e-mail de recuperação de senha de ponta a ponta antes de dizer ao Roberto que funciona.

### Conferências feitas no código em 09/12/2026

Faltam os valores reais das variáveis no Vercel, as configurações efetivas do build e o painel do Supabase.

- **Fotos do corpo no cadastro:** desligadas por padrão, como diz o §10s.
  - Quem decide é o servidor: `MOBILE_SIGNUP_BODY_PHOTOS_PROJECT_REF` precisa estar definida com o ref do staging (`signup-body-photo-switch.ts`). A produção é recusada no próprio código.
  - O iOS não tem chave própria: mostra a tela quando o servidor responde que está disponível (`SignupBodyPhotoAvailability.swift`).
  - O "liberado no 1.0(7)" do grupo só vale se essa variável estiver definida no BFF de staging.
- **Reavaliação de 14 dias:** inalcançável no build atual por padrão.
  - No servidor, as rotas `/reevaluation/*` respondem 503 sem `MOBILE_CURRENT_CLINICAL_PROJECT_REF` igual ao ref do staging (`current-clinical-runtime-switch.ts`).
  - No iOS, o runtime só vira `.currentV1` com `PERFORME_CURRENT_CLINICAL_RUNTIME=current_clinical_v1`, e essa chave não está no `Info.plist` (`PerformeRuntimeConfiguration.swift`). O app fica em `.legacy`, sem a captura de fotos da reavaliação.
  - Ligar isso é interruptor no servidor e no build, com o ok do Eduardo.
- **Recuperação de senha:** o caminho do código está completo, mas depende de configuração fora dele.
  - O app chama `resetPasswordForEmail` sem `redirectTo`, e a troca acontece na página `/api/mobile/v1/auth/password-recovery` do BFF de staging. Essa página exige `MOBILE_PASSWORD_RECOVERY_PROJECT_REF`.
  - Só funciona se o template de e-mail do Supabase usar `#token_hash={{ .TokenHash }}&type=recovery` (`docs/mobile/password-recovery.md`) com SMTP próprio.
  - Em 29/10 o staging estava com `{{ .ConfirmationURL }}` e sem SMTP próprio, o que quebra o fluxo.
  - Antes de dizer ao Roberto que funciona, conferir o painel e mandar um e-mail real.

## Perguntas ao Roberto

Perguntas fechadas, sem termo técnico. As respostas viram decisão registrada, com data. O texto completo, com o que o app faz hoje e os IDs, está em `_CONFERENCIA-E-PERGUNTAS.md`, no inventário.

**Conversa (destravam as Ondas D e G)**
1. No card depois de cada registro, manter os emojis do WhatsApp (🔥 🎯 💪 🏃🏻 📊) ou usar ícones do app?
2. Ordem dos balões depois do registro. Você pediu duas ordens diferentes: (A) registro → card → comentário → frase de incentivo (14/07); (B) registro → comentário → incentivo → card (junho). Qual vale?
3. O aviso de bloco fechado e o bom dia aparecem (A) só quando a pessoa abre o app ou (B) também como notificação do celular?
4. "40 min de musculação e 20 min de bike" numa mensagem: registrar as duas (A) ou perguntar uma por vez (B)?

**Cálculo**
5. O déficit do dia aparece (A) só depois de o dia fechar ou (B) parcial, marcado como parcial?
6. Meta 1.841, comeu 1.996, exercício 504: o app mostra déficit de 849 (500 − 155 + 504, a sua conta de 21/05). Está certo (A), ou o certo é 349 (B)?
7. Bloco de manutenção e ganho de massa: (A) também 7.700 kcal ou (B) 14 dias de saldo, com qual número?
8. Déficit pela fome (muita 400, moderada 500, pouca 600), como hoje (A), ou proporcional ao peso (B)?
9. Quem passa da recomposição para a manutenção desce o déficit aos poucos (A semanal, B quinzenal) ou passa direto (C)?
10. Prazo até a meta sem gordura corporal informada: estimar pelo IMC (A) ou só com gordura (B)?
11. Peso-alvo escolhido pela pessoa: a reavaliação pede só o peso (A) ou peso e gordura (B)?
12. Pontos só por comportamento (registrar, treinar, bater proteína), nunca por peso ou calorias (A)?
13. Lista curta dos valores de alimentos que você viu errados (Nutella, Rap10 e outros), com o valor certo.
14. Cardápio semanal: cada dia pode variar até 15% da meta (A) ou deve ficar no máximo na meta (B)?

**Cadastro e reavaliação**
15. Gordura pelas 3 fotos: usar a média das 3 leituras (A, como hoje) ou o menor valor da faixa (B)?
16. A pergunta de fome fica só para a recomposição (A) ou para todos (B, como hoje)?
17. As perguntas de água e de "costuma seguir plano alimentar" saem do cadastro (A) ou ficam (B)?
18. Integração com o Apple Saúde/relógio: continua em backlog (A) ou entra agora (B)?

**Escopo e unidades**
19. O Flow monta rascunho de cardápio e de treino para revisar: está bom assim (A), deve perguntar hábitos antes (B), ou usar também as fotos do corpo (C)?
20. O app é só kg e cm (A) ou aceita também libras e polegadas (B)?
21. "1 xícara de arroz": mostrar só gramas (A) ou a medida digitada junto das gramas (B)?
22. Três prints circulados sem texto (16/04 "Hoje zerado"; 00000922; 00001140): o que estava errado em cada um?

## Teste no simulador — 10/12/2026

Conta QA no staging, iPhone 17 do simulador, prévias do BFF de staging
publicadas a cada correção (a última traz os commits até `2399e62b`).

| Cenário | Frase | Resultado |
|---|---|---|
| Histórico | abrir a conversa | **Corrigido.** Dava "Não consegui carregar o histórico agora" (503). Causa: a leitura do comentário da C2 (`read_registration_education_v2`) não estava na lista de leituras do histórico e fechava a requisição inteira. O histórico agora lê o texto gravado e nunca gera nem grava (`educationReadOnly`), commit `1133d242`. |
| W3 estimar | "tomei 1 copo de bebida achocolatada" | Registrou 200 g, 166 kcal, estimado. |
| W3 estimar | "1 iogurte natural" | Registrou 170 g, 88 kcal, estimado. |
| C4 troca | "Troca o iogurte natural por iogurte grego" | **Três defeitos, corrigidos.** (1) O roteador perguntava "registrar ou sugestão de troca?" em vez de tratar como correção: a checagem estreita de correção agora também vale quando o modelo pede esclarecimento (`e33b259a`). Perguntas de conselho ("Posso trocar o arroz por batata doce?", "Dá pra substituir…?", "Se eu trocar…") continuam com a pergunta do modelo (`2c8dd473`, achado da revisão). (2) O app só procurava o item entre as refeições já lidas, e o cartão do histórico só lê a refeição quando "Editar item" abre: agora a resposta lê antes até 12 refeições de hoje (`18c5bcc3`). (3) "Trocar … por …? / Aplicar" aparecia e sumia em segundos, quando a resposta passava para o histórico: o cartão da resposta agora fica, só com as ações (`2399e62b`). **Conferido de ponta a ponta:** "Trocar iogurte natural por iogurte grego?" continua na tela depois de 42 s; "Aplicar" abre o lápis com "iogurte grego" e 170 g; ao salvar, o item do almoço vira iogurte grego, 170 g, 111 kcal no banco. |
| W10 dois treinos | "fiz 40 min de musculacao e 18 min de bike" | Registrou os dois treinos, com um comentário para cada. **Gasto ficou vazio** nos dois: ver pendência abaixo. |
| "Adiciono ou corrijo?" | lanches seguidos ("lanchei 1 tangerina") e duas ceias ("na ceia comi 1 iogurte natural", depois "… 1 iogurte grego") | **A pergunta nunca aparecia; corrigido no iOS (10/12).** A leitura das refeições anteriores ficava num `.task` pendurado num `Group` vazio, e o SwiftUI passa os modificadores de um `Group` para os filhos: sem pergunta ainda, não havia filho, e a leitura nunca começava (registro temporário: "c4task start" nunca aparecia; `earlier=` vazio). A leitura agora fica no fundo da resposta da refeição, que está sempre na tela (`FlowConversationAddOrCorrectLoader`). **Conferido:** a pergunta aparece com os lanches das últimas 2 h (a banana das 17:19 ficou de fora, o ovo das 18:24 entrou); "Somar" fecha a pergunta sem gravar; com uma ceia anterior, "Era correção" pede confirmação e desfaz só o iogurte natural (o banco ficou só com o grego, e o total caiu de 1.926 para 1.839 kcal). **Era o aberto daqui (corrigido em 10/12, `61ccd016`, decisão do Eduardo: "Era correção" apaga de verdade):** com várias refeições anteriores, ou passados os 5 minutos do "Desfazer registro", "Era correção" abria a tela Registro, que neste app só mostra o alimento. Agora o "Desfazer registro" da conversa aceita `"reason":"add_or_correct"`, que tira só o prazo de 5 minutos; continuam valendo registro nunca editado, dia aberto, mesmo dia local e a checagem do estado completo (migration `20261210060000`, aplicada no staging com ok do Eduardo; teste `supabase/tests/conversation_meal_add_or_correct_undo.sql`, 12 checagens; hash do pedido igual no Postgres, no servidor e no app). O app apaga os registros anteriores um de cada vez, relendo cada refeição antes (a versão cobre os totais do dia, que mudam a cada exclusão; achado da revisão adversarial), e para no primeiro que não sair. Registro editado ou que mistura outra refeição continua abrindo a tela Registro. **Conferido no simulador (preview `dpl_88efrt…`):** "lanchei 1 iogurte natural" às 19:03 perguntou pela pera das 17:42; "Era correção" → "Apagar o anterior" tirou a pera 2 h 23 min depois de registrada (`undo_registration` no banco, total do dia de 3.673 para 3.619 kcal) e a pergunta sumiu. Vários registros de uma vez: coberto por teste do app, não visto no simulador (os outros lanches do dia já tinham passado das 2 h). **Pendência baixa:** o servidor não confere que existe um registro novo da mesma refeição nas 2 h; com o motivo, qualquer registro nunca editado de hoje pode sair pela conversa (o dono já pode apagar pela tela Registro). |
| C3 lixeira | "lanchei 1 ovo cozido e 1 fatia de pao integral", depois a lixeira do pão em "Editar item" | **Funciona.** Pede confirmação ("Tirar este alimento? … Dá para desfazer por 5 minutos"); o pão sai do banco e o total cai de 1.361 para 1.323 kcal acima da meta. "Desfazer: devolver o alimento" devolve o pão (15 g, 38 kcal, como linha nova) e o total volta a 1.361. |

**Decidido em 10/12/2026 pelo Eduardo: treino sem intensidade conta como
moderada no gasto.** Regra em `docs/CALCULO-MPP.md` §2d. Vale no staging desde
10/12, nesta ordem: primeiro a prévia do BFF `dpl_H5m57FjNxBrfnm7TtB9TKwAGrXWP`
(fonte `66ee41f6`), que aceita gasto com intensidade nula; depois, com ok do
Eduardo, a migration `20261210050000_conversation_workout_default_moderate.sql`
(ensaio com rollback, uma transação, histórico registrado). Prévias mais
antigas recusam esse gasto: os aparelhos têm que usar a prévia nova.
Conferido no simulador com a frase exata "fiz 40 min de musculacao e 18 min de
bike": musculação 40 min com 288 kcal, bicicleta 18 min com 173 kcal,
intensidade gravada vazia. O card do dia ainda mostrou "Gasto do exercício
indisponível" porque a conta tinha dois treinos de antes da mudança, sem gasto
(treinos antigos não mudam, e o dia fica incompleto). O texto abaixo descreve
como era antes.

**Era pendência de cálculo — treino sem intensidade fica sem gasto.** No staging,
os 19 treinos da conversa com intensidade ("leve" ou "moderada") têm
`estimated_kcal`; os 2 sem intensidade (os de hoje) não têm, e então não
entram no bloco. Vale para qualquer treino pela conversa, não só para a W10.
O agente do WhatsApp assumia "moderada" quando a pessoa não dizia
(`packages/agent/src/workout-registration-preparation.ts:117`); o app decidiu
"sem padrão" (`conversation-workout-authority.ts`, "No default exists"). Mudar
é regra de cálculo (`docs/CALCULO-MPP.md` §2d não fala de intensidade
ausente): precisa da decisão do Eduardo, e depois código, teste e doc juntos.

**Outros achados abertos:**
- **Resolvido no iOS (10/12):** a conversa ficava em branco (barra de
  rolagem sem conteúdo) ao abrir o app e logo depois de tirar e de devolver
  um alimento. Um registro temporário mostrou a rolagem parada no fim certo
  (4037 de 4037) e a lista dizendo que nenhuma linha estava visível. A causa
  era a `LazyVStack` que entrou em `0e0a476a`: ela media as linhas tarde, e a
  altura do conteúdo deixava de bater com o lugar onde as linhas eram
  desenhadas. A lista voltou a ser um `VStack` comum, como era antes. O
  histórico vem em páginas de 10, então desenhar todas as linhas custa pouco.
  Ficou também uma guarda em `FlowTranscriptPositioning`: se o conteúdo
  encolher e a rolagem passar do fim, ela volta para o fim real (testes em
  `FlowTranscriptPositioningTests`). Conferido no simulador: três aberturas
  seguidas, tirar o queijo pela lixeira e desfazer, sem tela em branco. O
  banco do staging conferiu os dois itens de volta.
- **Corrigido no servidor (10/12), `d8f4cfa6`:** o comentário depois do
  registro às vezes repetia o nome do item e terminava com pergunta ("pera tem
  a maior contribuição de energia e pera a maior contribuição de proteína. …
  Quer me contar o que você prefere…?"). Não era o texto da IA (a guarda já
  recusa qualquer "?"): era o texto fixo revisado (catálogo v1), que aparece
  quando a IA é recusada ou demora. Nos balões, esse texto agora não pergunta
  nada e cita uma vez o alimento que lidera energia e proteína; com um item
  só, vira "A porção de pera define a energia e a proteína deste registro;
  mudar a quantidade muda as duas." O texto canônico v1, que o app confere,
  não mudou, então não precisa de build. No staging, 8 de 28 comentários
  caíram no texto fixo (4 `phantom_food`, 4 `unsolicited_suggestion`, fora os
  atrasos, que não ficam gravados). A guarda recusava palavras que o próprio
  alimento implica: "fruta" para pera ou maçã; chocolate, leite e açúcar para
  bebida achocolatada. Isso deixou de ser recusado (golden
  `audit-12-10-flow-education-implied-food.test.ts`). **Não coberto:** o
  texto recusado não fica gravado, então os comentários do teste são os
  prováveis, não os exatos; o café com arroz e frango e as quatro recusas
  `unsolicited_suggestion` não foram reproduzidos. **Conferido no staging**
  (prévia `dpl_6kVDocQFoYquHRNSfaScuPDaFH8q`, fonte `d8f4cfa6`): "lanchei 1
  pera" teve a IA recusada de novo, agora como `unsolicited_suggestion`, e o
  balão mostrou "A porção de pera define a energia e a proteína deste
  registro; mudar a quantidade muda as duas. Seu bloco de longo prazo conta os
  dias já fechados; este registro não gera crédito imediato.", sem pergunta.
  Para entender as recusas `unsolicited_suggestion` seria preciso guardar o
  texto recusado, e a tabela hoje não aceita (pede migration).
- Os GETs de acompanhamento ainda podem gerar o comentário da C2 dentro de
  2 minutos (custo dobrado; achado LOW da revisão). **Mantido de propósito
  (10/12):** quando o envio volta "pendente", o GET é o primeiro a ver o
  registro salvo, e deixá-lo só leitura tiraria o comentário. O custo dobra
  só se dois pedidos correrem juntos; o texto gravado é sempre o primeiro.
- Os logs de diagnóstico do histórico (`c052e008`, `c3d6f183`) continuam no
  código; dá para tirar quando o histórico estiver estável.
- **Pedido de cardápio pela conversa ficava sem resposta (corrigido no
  servidor em 10/12, `4586c6f6`).** No staging, "Monta um cardapio para a
  semana com lista de compras" virou "Mensagem não registrada" e, depois,
  "Não sei se a mensagem chegou", para sempre. O log novo (`6383adf1`, só o
  código do erro e os nomes das funções) mostrou a causa: o dia da conta QA
  tinha dois treinos sem gasto estimado (de antes da regra "moderada"), e a
  leitura do dia do Flow recusa esse dia com 409
  `day_energy_client_update_required`. A conversa tratava esse 409 como
  "mudou o escopo" e derrubava a mensagem inteira. Agora esse código cai na
  resposta curta, que lê o dia com o gasto marcado como indisponível; a
  verificação de escopo continua antes de gravar. Golden com a frase exata em
  `flow-chat-service.test.ts` (falha sem a correção). Revisão independente:
  sem achado alto. **Conferido no simulador** (prévia
  `dpl_7diWBZ5eivyGPsbhZJCJxr9GFxWj`): "quero um cardapio da semana com lista
  de compras" recebeu resposta em 3,6 s.
  - **Correção completa (10/12, `a34acd98`).** O Flow completo agora lê o dia
    como a tela Hoje (`day_energy=field_availability_v1`): treino sem gasto
    vira gasto **indisponível**, nunca zero. Os textos do motor tratam isso:
    status do dia ("Exercício registrado: gasto indisponível"), "posso comer
    mais porque treinei?" (sem número, mesma regra), contexto de energia (o
    balanço COM exercício fica indisponível em recomposição) e os fatos das
    ferramentas (`exercicio_indisponivel`). A comida não muda (SEM exercício).
    Nenhuma fórmula mudou; registro em `docs/CALCULO-MPP.md`. Golden
    `audit-12-10-flow-unknown-workout-energy.test.ts` e teste do port (falha
    sem a correção). Revisão independente: sem achado alto; o médio (fatos das
    ferramentas sem aviso) foi corrigido na mesma mudança. A resposta curta
    continua como reserva para outros erros desse tipo.
  - **Conferido no simulador** (prévia `dpl_2Edts59QoNFQcLGwrTYJuPQSta1L`,
    mesmo dia com os dois treinos sem gasto): "monta um cardapio da semana com
    lista de compras" foi respondido pelo Flow completo em 43,5 s, com
    "Revisar sugestão". O rascunho tem 7 dias, 28 refeições e lista de compras
    com 15 itens, e a tela de revisão mostra a lista no fim. Não confirmei o
    plano (ficou rascunho). "posso comer mais hoje porque treinei?" respondeu
    "O treino registrado hoje está sem gasto estimado. Ele acelera o bloco de
    7.700 kcal, mas não apaga esse excedente."
  - **Observações, sem correção:** a resposta no chat mostra o cardápio por
    dia com "Total do dia" e a lista separa "banana" de "banana prata". A
    resposta curta ainda diz que não monta cardápio quando é ela que responde
    (só em erro ou tempo esgotado do Flow completo).

- **Teste no iPhone do Eduardo pelo espelhamento (10/12, noite).** Build 108
  (mesma fonte do app da 106; só mudam o endereço da prévia
  `dpl_2Edts59QoNFQcLGwrTYJuPQSta1L` e o recibo dela) instalada pelo Wi-Fi.
  A build 107, feita antes, tinha o recibo da prévia antiga e foi trocada pela
  108. Na conta do Eduardo:
  - "Como estou hoje?" foi respondido pelo Flow completo em 17 s, pelo servidor
    novo.
  - **Achado (já existia antes da correção, desde 14:51):** toda resposta do
    Flow repete as respostas de todas as perguntas anteriores do dia ("respondo
    tudo em ordem"), e cada uma termina com "O Bloco 7.700 é exibido apenas na
    recomposição corporal." (resposta a uma pergunta antiga). Causa: com a
    leitura clínica atual, o histórico vai ao modelo só com as mensagens da
    pessoa e sem as respostas do Flow (`pipeline.ts`, `recentMessages` filtrado
    por `role === 'user'`, de `5f1af80a`, feito para o modelo não repetir
    números antigos). O modelo vê perguntas "sem resposta" e responde tudo de
    novo. **Corrigido em 10/12 (`0f5cbe95`):** as respostas do Flow voltam ao
    histórico com cada número trocado por "#" (`flowClinicalHistoryReply`), e o
    Flow recebe a regra `FLOW_CLINICAL_HISTORY_RULE` (o que já tem resposta está
    respondido; não copiar números nem afirmações antigas de meta, fase ou
    bloco; nunca escrever "#"). Golden
    `audit-12-10-flow-history-keeps-replies.test.ts` com as frases exatas do
    dia (falha sem a correção); agente 6.775 testes ok. Revisão independente:
    sem achado alto; os dois médios (afirmações antigas sem número e o modelo
    copiar "#") viraram a regra acima. Prévia
    `dpl_DDtWvWboscySwNYqk8M9VX2Vkqvf`; build 109 instalada pelo Wi-Fi no
    iPhone. **Conferido no simulador** (conta QA, mesma prévia e mesma
    configuração da 109): "o que e o bloco 7700?" e depois "quanto de agua devo
    beber?"; a segunda resposta tratou só da água, sem repetir a anterior e sem
    "#". **Conferido no iPhone** (build 109, conta do Eduardo, pelo
    espelhamento, 10/12 21h10): "O que e o bloco 7700?" e depois "Quanto de agua
    devo beber?". Cada resposta tratou só da sua pergunta (298 e 471
    caracteres, cerca de 4,5 s; antes eram 700 a 1.046 caracteres repetindo o
    dia), sem "#". A resposta do bloco ainda termina com "O Bloco 7.700 é
    exibido apenas na recomposição corporal.", o que ali é pertinente.
  - **Cardápio não saiu na conta do Eduardo:** o Flow disse para tentar "quando
    o servidor estiver estável", sem chamar ferramenta nenhuma (nenhum rascunho
    criado, sem erro no log). Nessa conta a meta de calorias aparece como
    "indisponível" (a faixa Hoje também some), embora a mensagem de bom dia
    tenha mostrado 2.988 kcal. **Causa não investigada.** Na conta QA o
    cardápio funcionou (ver acima).
  - Digitar pelo espelhamento embaralha o texto quando é rápido; em partes
    funciona.

- **Meta "indisponível" na conta do Eduardo (investigado em 10/12, sem
  correção).** O registro do dia (`daily_snapshots`) de hoje está sem
  `calories_target`. Em 14 dos 16 dias desde 18/11 foi assim; só 04/12 e 09/12
  ganharam 2.988 kcal, e só na hora do fechamento (`daily_closer.completed`
  às 14h48 de 10/12). Durante o dia a leitura clínica aceita só a meta gravada
  no dia (`calories_source = 'daily_snapshot'`), então a meta, o balanço e o
  cardápio ficam indisponíveis. A abertura da manhã mostrou 2.988 kcal porque
  lê a meta calculada, não a gravada.
  Causa: quem grava a meta do dia é `apply_mobile_clinical_daily`
  (`clinical-daily-effect.ts`, chamado no registro de refeição e na leitura).
  Ele foi chamado 691 vezes para essa conta desde 18/11 e respondeu sempre
  `clinical_episode_unavailable`, porque a conta não tem episódio clínico
  (`private.mobile_clinical_episode_events` vazio). A fase dela (ganho de
  massa, cadastro de 27/09) veio do jeito antigo, pelo perfil. O episódio só
  nasce na reavaliação, na confirmação da primeira fase ou na transição de
  conta antiga. O cálculo em si está pronto: com o contexto capturado (sem
  gravar), `calculateClinicalSnapshotTargets` dá APPLICATION, pronto, 2.988
  kcal. Outra conta antiga (`871b46dd`) está igual: 5 de 5 dias sem meta. A
  conta com episódio (`074111c6`) tem meta todos os dias. A conta de teste
  tem meta só no dia do cadastro (10/12) e também não tem episódio; amanhã
  deve cair no mesmo caso (não conferido). No WhatsApp a meta vinha sempre do
  perfil, na hora do registro (`loadDailyTargets`).
  **Correção decidida pelo Eduardo em 10/12 ("a academia nova passa a aceitar
  a ficha antiga"):** migration
  `20261210070000_mobile_clinical_legacy_profile_daily_target.sql`. Conta do
  cadastro antigo com fase no perfil e sem episódio recebe, no dia aberto e só
  se ele estiver sem meta, a meta calculada pelo perfil (a mesma do cadastro do
  app), com as travas de segurança do cadastro. O recibo continua igual, então
  nenhum BFF precisa mudar. A regra está em `docs/CALCULO-MPP.md`.
  Revisão independente: sem achado alto. **Pendência explícita (médio):** no
  dia em que uma conta dessas fizer a reavaliação (TRANSITION_FULL), o dia já
  terá a meta do perfil sem origem registrada; se a fórmula antiga for de
  relatório (`origin = 'report'`), a meta nova pode ficar para o dia seguinte
  (inferido pela leitura de `clinical-snapshot-calculation.ts`, não testado).
  **Aplicada no staging em 10/12 21h25** (registrada em
  `supabase_migrations.schema_migrations`). Antes, testada no staging dentro de
  transação desfeita. **Conferido no iPhone** (build 109, conta do Eduardo,
  espelhamento): ao abrir o app, o dia ganhou 2.988 kcal / 144,9 g; a faixa
  "Hoje" voltou (2.065 kcal restam para comida, 74,5 g de proteína faltam);
  "Quanto ainda posso comer hoje?" respondeu 2.065 de 2.988 kcal e 70 de
  144,9 g. **O cardápio da semana ainda falhou**, por outro motivo: o Flow
  perguntou restrições, e depois de "sem restrição, como de tudo" o gerador de
  dieta foi chamado (a meta agora chega até ele), mas a 1ª tentativa devolveu
  JSON inválido (`diet-generator json_parse_error` aos ~55 s) e a 2ª não coube
  no tempo do turno (73,5 s, `conversation_turn_reply_unavailable`). A pessoa
  viu "Não consegui responder agora". **Corrigido em 10/12 (`d652acde`):**
  antes de descartar a resposta, o gerador tira só as vírgulas que o JSON
  proíbe (antes de `}`/`]` ou repetidas), fora de textos; o plano continua
  passando pelo schema e pelas checagens de kcal e proteína. O evento de falha
  guarda ±30 caracteres em volta do erro. > Cenário exato NÃO reproduzido: o
  texto gerado não foi guardado; a golden
  `audit-12-10-flow-weekly-menu-stray-comma.test.ts` usa um plano semanal com
  as metas do dia e uma vírgula sobrando, que dá a mesma mensagem de erro. A
  revisão independente lembra que a mesma mensagem também aparece com chave
  sem aspas ou comentário no JSON; se repetir, o trecho guardado mostra a
  causa (pendência da audit 2026-12-10). Agente 6.781 testes ok. Prévia
  `dpl_HG77xFJQ2kPScSWJxiSUpfjqXAUY`; build 110 instalada no iPhone pelo
  Wi-Fi. **Conferido no simulador** (conta QA, mesma prévia): "monta um
  cardapio da semana pra mim, sem restricao, como de tudo" → sugestão pronta
  em 41 s, com "Revisar sugestão". **No iPhone não conferi:** o espelhamento
  deu "Tempo esgotado" ao conectar.

- **Duas quantidades no mesmo alimento → 409 e app preso (iPhone, 10/12, build
  101). Corrigido em 12/12 (`cde5e039`) e conferido com o modelo real.** Cinco frases
  falharam com `reference_binding` (14:40 a 14:46 UTC). Regra nova em
  CALCULO-MPP §9l; golden `conversation-meal-two-quantities.test.ts`, com as
  frases exatas.

  | Frase | Antes | Depois (teste, rótulos inferidos) |
  |---|---|---|
  | almocei 150 g de arroz, 100 g de feijão e 1 bife grelhado de 120 g | 409 | grava 150, 100 e 120 g |
  | comi 1 banana e 1 iogurte natural de 170 g | 409 | grava; iogurte 170 g |
  | comi 1 tapioca de 70 g com 30 g de queijo minas | 409 | grava 70 e 30 g |
  | almocei 200 g de macarrão com molho de tomate e 100 g de carne moída | 409 | grava o prato 200 g e a carne 100 g |
  | jantei uma omelete de 3 ovos com tomate | 409 | pergunta; nada gravado |
  | tomei 1 scoop de whey com 200 ml de leite | "Não consegui identificar…" | grava (whey 30 g) |
  | comi 100 g de batata doce e 120 g de tilápia | nome não reconhecido | **não mexido**: "batata doce" tem duas linhas no catálogo, cozida e crua (causa inferida) |

  Revisão independente: 2 achados altos (peso total multiplicado; gordura,
  castanha e queijo contados como metade do prato) e 2 médios. Corrigidos no
  mesmo commit, com uma segunda rodada sem achado alto. Fica como já era: com o
  "com" rotulado dentro do nome, gordura, castanha ou bacon ainda contam como
  metade do prato ("200 g de iogurte com castanha"). **Pendências:** repetir com o modelo real (precisa de prévia); os
  envios já presos continuam presos; "1 lata de 350 ml de cerveja" e "3 ovos de
  50 g cada" ainda perguntam; uma refeição antiga com pergunta em aberto e um
  "de" solto entre dois alimentos pode falhar ao abrir a pergunta (inferido).
  **Conferido em 12/12, 20h03 a 20h08, com o modelo real:** prévia
  `dpl_czFwqqHYpkSxUwHiWEBh46n79BgJ`, conta QA, app no simulador, frases exatas
  com acento. Nenhuma travou; nenhum erro ou aviso no log.

  | Frase | Resultado | Gramas e kcal | POST |
  |---|---|---|---|
  | arroz, feijão e 1 bife grelhado de 120 g | gravou | 150 g 192,4 · 100 g 76,4 · 120 g 289,6 | 11,4 s |
  | 1 banana e 1 iogurte natural de 170 g | gravou | 100 g 89 · 170 g 87,5 | 10,4 s |
  | 1 tapioca de 70 g com 30 g de queijo minas | gravou | 70 g 189 · 30 g 87 | 9,0 s |
  | 200 g de macarrão com molho de tomate e 100 g de carne moída | gravou | 200 g 247 · 100 g 200 | 10,6 s |
  | uma omelete de 3 ovos com tomate | perguntou | nada gravado | 4,2 s |
  | 1 scoop de whey com 200 ml de leite | gravou | 30 g 105,6 · 206 g 125,7 | 10,5 s |
  | 100 g de batata doce e 120 g de tilápia | perguntou o nome de "batata doce" | nada gravado | 4,7 s |
  | comi 2 bifes de 120 g | gravou | 240 g 480 | 8,9 s |

  Na omelete, o modelo respondeu com outra leitura (motivos
  `unaccounted_discourse` e `unit`), e não com `reference_binding`: o caminho
  novo que troca o 409 por pergunta não foi exercitado pelo modelo real, só pelo
  teste. **Achado, não corrigido:** o mesmo bife tem duas estimativas: "bife
  grelhado" 2,41 kcal/g e "bifes" 2,00 kcal/g. **Build 111 pronta e assinada,
  NÃO instalada:** o iPhone estava ao alcance, mas bloqueado.
- **Omelete, bife e batata doce (14/12): causa achada e regra aplicada.**
  - **Omelete:** testei as rotulagens possíveis da frase contra as contagens do
    log. Só uma leitura com sentido bate: "3 ovos" é a medida da omelete, o
    tomate é outro alimento e "uma" sobra. Vira pergunta porque falta a regra de
    quanto pesa um ovo na omelete. A fixture usa essa leitura, inferida; o
    servidor não guarda a resposta do modelo.
  - **Bife:** o plural não é o problema. "bife" e "bifes" usam 200 kcal/100 g;
    "bife grelhado" e "bifes grelhados" usam 241,36. O que falta é o preparo.
  - **Regras aprovadas pelo Eduardo em 14/12**, só no app
    (`docs/CALCULO-MPP.md` §9l): omelete ou ovos mexidos com os ovos contados
    pesam 50 g por ovo ("jantei uma omelete de 3 ovos com tomate" = 243 kcal);
    bife sem preparo conta como grelhado ("2 bifes de 120 g" = 579 kcal, antes
    480); batata doce sem preparo conta como cozida (100 g = 77 kcal).
  - Commit local, sem publicar. As frases não foram repetidas com o modelo real
    depois da regra. Foto, prato composto e "2 omeletes de 3 ovos" ficam como
    antes.
- **Planilhas de paciente dentro de prévias antigas (achado em 12/12).** O
  script rápido de 10/12 empacotava a raiz inteira do repositório, com 16 CSVs
  (cadastros e registros), contra a receita de `qa-build-cabo.md`. Foram 18
  prévias do BFF da staging. A Vercel guarda o pacote-fonte de cada uma; ele não
  é servido pelo site. O script foi corrigido e agora recusa CSV, zip, mídia e
  chave. Em 12/12, com o ok do
  Eduardo, 17 foram apagadas por ID, uma a uma, depois de conferir projeto,
  alvo preview, 16 CSVs no pacote local e nenhum alias; todas passaram a dar
  404. A documentação da Vercel prevê 30 dias de recuperação antes da exclusão
  definitiva (até cerca de 11/01/2027). Apagadas:
  `dpl_ATATuY7X5XLp8bK92iE5hcUqXeEd`,
  `dpl_6kVDocQFoYquHRNSfaScuPDaFH8q`,
  `dpl_88efrtSdshLfGVDzXiimbBRsJnc8`,
  `dpl_3Rq7dFqRCXC7owyT9Jpq2BH9tfQR`,
  `dpl_7TeHqQ5J1R4Jx3myjbCJsWHMTZgu`,
  `dpl_9kzrXyVStWqUB8exd3YvATftMazA`,
  `dpl_66n99rp62WsiuiFo2S23onKtCrge`,
  `dpl_E9w6vobZx9m5ECRcJNdQcETGwBef`,
  `dpl_6sxrRyMw9HVFJ5g2kmjpSGPuujns`,
  `dpl_2Edts59QoNFQcLGwrTYJuPQSta1L`,
  `dpl_7diWBZ5eivyGPsbhZJCJxr9GFxWj`,
  `dpl_DDtWvWboscySwNYqk8M9VX2Vkqvf`,
  `dpl_Lh1sFGWqi97kDjCXA2eWxy9jKRup`,
  `dpl_BE6wLaPmHZL1S33Li1L7W5h9BnNd`,
  `dpl_FceTM7JFMaqCtB4zveEEqvJn5pKf`,
  `dpl_H5m57FjNxBrfnm7TtB9TKwAGrXWP`,
  `dpl_GX4HiUYmTcNsdAefAkoNPog3nJ8p`.
  **Pendências do Eduardo:** (a) `dpl_HG77xFJQ2kPScSWJxiSUpfjqXAUY`, a 18ª,
  continua no ar porque a build 110 do iPhone a usa; só sai depois da 111
  instalada e com novo ok; (b) os CSVs estão no git desde 07/05/2026, e o
  repositório no GitHub está público: nenhum push até ele ficar privado.
- **"Ontem você consumiu 666 kcal" (10/12) não era erro.** O dia 09 fechou com
  666 (conferido na staging), e as mesmas refeições, repetidas no dia 10,
  somavam 666 naquela hora. Travado em `audit-12-09-daily-opening.test.ts`.
- **`day_close_failed` (10/12, 14:39 a 14:48 UTC): causa achada em 14/12.** Era
  chave duplicada no comprovante do fechamento, porque 04/12 foi fechado num
  teste com outro fuso e depois reaberto à mão. Não há dia preso hoje. O log
  agora guarda o código fechado do erro e o SQLSTATE.
- **Bom dia fecha o dia pelo caminho clínico (14/12).** Ele fechava pelo caminho
  original, sem o comprovante que o Flow exige para mostrar o balanço. Foi assim
  que 09/12 fechou, às 14:48 UTC de 10/12. Agora faz a mesma sequência do
  `/today`, e uma falha ali não derruba a conversa. Publicado só em prévia.
  O dia 09/12 continua sem comprovante: os dados não foram tocados.
- **Teste na prévia de 14/12** (`dpl_CjNVTjARUv3Kz4QW1b1K9TVTCKo2`, fonte
  `68d1d01a`, conta de QA, modelo real, conferido em `meal_logs`):

  | Frase | Gravou | POST |
  |---|---|---|
  | jantei uma omelete de 3 ovos com tomate | omelete 150 g 231 + tomate 80 g 12,3 = 243 | 10,2 s (a frio) |
  | comi 2 bifes de 120 g | 240 g 579,3 | 8,9 s |
  | comi 100 g de batata doce e 120 g de tilapia (sem acento) | batata 76,8 · tilapia **180, 8,4 g de proteína** | 8,5 s |
  | almocei 150 g de arroz e 120 g de frango grelhado (regressão) | 192,4 + 191, igual a 10/12 | 8,7 s |
  | comi 100 g de batata doce e 120 g de tilápia | batata 76,8 · tilápia 156, 26,4 g de proteína | 8,9 s |

  - **Achado, não corrigido:** a estimativa por categoria (`estimateMacros`) só
    reconhece o peixe com acento. "tilapia", "salmao" e "camarao" não casam com
    a regra; "tilapia" caiu no genérico (150 kcal e 7 g de proteína por 100 g).
    É anterior às três regras. **Corrigido em 14/12** com o ok do Eduardo
    (`docs/CALCULO-MPP.md` §9m), só para os peixes e frutos do mar que já
    tinham regra. Conferido na prévia de 14/12 à tarde: 156 kcal e 26,4 g.
  - **Bom dia: NÃO provado na prévia.** 12/12 fechou às 16:30:46 UTC com
    comprovante, mas quem fechou foi o `/today`, que chegou antes do bom dia
    ao abrir o app. A correção segue coberta só por teste automático. A conta
    de QA não tem outro dia vencido aberto; 14/12 vence à meia-noite.
- **Resposta antes do comentário (14/12), em prévia e na build 112.** O Flow responde
  com o cartão e o saldo prontos, e o comentário da IA chega depois. No app (a
  partir da 112) o terceiro balão mostra "Escrevendo um comentário…" e vira o
  texto sem a pessoa sair da tela; o cartão não muda. Se não chegar em 18 s,
  fica o texto fixo. Trocar de conta apaga a espera. Atrás de chave, desligada
  por padrão e ligada só na prévia `dpl_GeNeHdAvhWabwiyUiDNja8un8iL1`.
  - Testado no simulador com a conta de QA: 7 frases e 1 foto. POST a quente de
    5,1 s a 6,3 s (antes, 8,5 s a 8,9 s); tempos por etapa em
    `flow-fluidez-servidor.md`. Frases e calorias certas.
  - Na foto, arroz (140 g) e feijão (100 g) foram gravados e a farofa virou
    pergunta.
  - O comentário troca no mesmo lugar, sem mexer no cartão. Com o app encerrado
    logo após o envio, ele foi gravado e apareceu ao reabrir.
  - **Build 113 (commit `53751e43`, prévia `dpl_G88cScJR9D61AecyYxbe4nPQEyYM`):**
    o app lê só o comentário que falta. Ele aparece 1,9 s (treino) a 3,2 s
    (refeição) depois do cartão; antes, 7,7 s. Não instalada por nós.
  - Parte dos comentários da IA era recusada e ficava o texto fixo (4 de 8 na
    112; 1 de 4 na 113): tratado no item abaixo.
  - **Aberto:** um toque em enviar pode não fazer nada
    quando o app está conferindo mensagens antigas sem resposta (a conta de QA
    tem 5; o segundo toque funcionou). Já existia. O bom dia segue sem
    prova.
- **O que o comentário diz (14/12).** Com a comida 2.038 kcal acima da meta, ele
  disse "Você segue escolhendo refeições que fazem sentido para o seu
  objetivo". E metade caía no texto fixo. O que mudou em
  `flow-registration-education.ts` (pedido `flow-education.2026-12-14.1`):
  - **Dia acima da meta:** o servidor manda só se passou ou não, pelo excedente
    de comida já salvo no registro (sem exercício, sem conta nova). Nesse caso
    vale só o que o alimento traz: elogio e crítica são recusados
    (`praise_over_target`). Sem o dia, sem meta ou com saldo oculto, nada muda.
    No treino também não.
  - **Orientação:** o servidor escolhe um alimento (mais de 20 g de carboidrato
    ou 15 g de gordura em 100 g, numa porção que pese) e manda o valor pronto.
    Sem essa linha, o comentário não orienta. Reduzir ou trocar fruta, aveia,
    batata doce ou integral é recusado (`misplaced_guidance`), e mandar
    acrescentar comida também.
  - **Número em 100 g:** precisa bater com um alimento do registro
    (`wrong_number`). O comentário do mamão de 18:13 tinha esse erro: 8,35 g
    era de 80 g.
  - **Texto recusado:** a IA recebe o motivo e tenta mais uma vez, dentro dos
    mesmos 8 s. Recusado de novo, fica o texto fixo.
  - "Energia para o resto do dia" passa só como efeito do alimento ("traz
    energia…"). Saldo ("ainda tem 300 kcal de energia…") e conselho continuam
    recusados.
  - Prova: `audit-12-14-comment-tone-and-guidance.test.ts`, com as oito
    refeições e os excedentes salvos das 18:05 às 18:13 UTC. P01-050, P05-018 e
    P05-020 continuam recusados, sem mudar os testes.
  - A revisão adversarial achou oito pontos, todos tratados antes do commit. O
    pior: a primeira versão deixava passar saldo do dia escrito como "energia".
  - **Palavra com gênero sobre a pessoa** ("manter você saciado") é recusada
    (`gendered_person`). "Corpo nutrido" e "prato satisfatório" passam.
  - **Fica sabido:** a guarda de número não confere de qual alimento é o valor.
  - **Com a IA real** (14/12, as oito refeições, 160 comentários por rodada,
    metade com três comentários recentes reais; rodado pela sessão principal):
    - Primeira rodada: nenhum no texto fixo, mas dois furos, fechados depois:
      "reduzir o arroz e aumentar a de feijão" (3 casos) e a palavra com
      gênero (7).
    - Código final: 2 de 160 no texto fixo (1,3%), os dois acima da meta. Na
      primeira tentativa, 15 de 80 recusados acima da meta e 9 de 80 dentro.
      Metade saiu em até 1,4 s; o mais lento, em 5,7 s.
    - **Recusa conhecida e aceita:** "sustenta melhor ao longo do dia" conta como
      fala do resto do dia (`later`). Foi a causa dos dois textos fixos.
  - **No ar:** commit `44b3fedc`, prévia `dpl_6fAAru4src9XPxmBobQaikqWWxoa`.
    No simulador, com a conta de QA de 3.177 a 3.750 kcal acima da meta, os
    quatro comentários vieram da IA, neutros. No arroz com frango, a primeira
    tentativa foi recusada por `wrong_number` e a segunda valeu. Dentro da meta
    só foi testado na bateria: a conta de QA já estava acima.
  - **Aberto: o comentário pode ficar fora da tela.** No frango ele apareceu
    (registro 19:26:20,1 UTC; comentário gravado 19:26:24,0; na tela no quadro
    das 19:26:25,3). Nos outros três, foi gravado cerca de 2 s depois do
    registro, mas não aparece nos quadros depois do envio: a pergunta "Este é
    mais um lanche…" e o painel "Editar item" o empurram para cima. Só se vê
    rolando a conversa. Não corrigido: espera a decisão do Eduardo.
  - **Build 113 refeita**, com este comentário e a leitura na hora. Conferida e
    instalada no iPhone do Eduardo pela sessão principal em 14/12; a conversa
    ainda não foi vista aberta nele (o celular estava bloqueado). Existe outra 113, só com a leitura na hora
    (`build113-paridade`, fonte `53751e43`): usar a de `build113-comentario`.
- **"comi no lanche…" e "comi na ceia…" não são entendidas (achado em 14/12, não
  corrigido).** "comi no lanche 1 banana e 30 g de aveia" e "comi na ceia 30 g de
  queijo minas e 100 g de melancia" receberam "Não consegui identificar a
  refeição". A IA leu certo (2 alimentos, relato), mas a conferência recusou com
  `unaccounted_discourse`: em `conversation-meal-interpretation-validation.ts` a
  refeição só é aceita antes do verbo ("no lanche, comi…"), não logo depois.
  Nada foi gravado.
- **Outras palavras com o mesmo defeito de acento (achado em 14/12, não
  mexido):** melao, maca, pessego, rucula, agriao, chicoria, coxao mole, cara,
  tuberculo, amendoa, avela, macadamia, adocante, acucar e "cacao" (pode ser
  cação ou cacau). Os plurais "salmões" e "camarões" não casam nem com acento.
  Precisa de decisão do Eduardo.

## Pendências explícitas

- **Contratos e builds:** W1, W2, W4, W5 e W7 exigem um contrato novo entre o servidor e o iOS (C1 a C5) e um build. Não cabem num ajuste de servidor sem quebrar o leitor atual.
- **Migrations:** a C2 (comentário por IA; `20261209230000_registration_education_v2.sql` pronta e testada no Postgres local, não aplicada), duas atividades numa mensagem (gramática `20261210000000` e ligação `20261210010000`, aplicadas no staging em 09/12), excluir um item pela conversa (C3, tipo `remove` na edição ligada; `20261209200000_conversation_meal_item_removal.sql`, já aplicada no staging em 09/12) precisam de migration. Excluir a refeição inteira não precisa: a tela do registro já faz. Todas dependem do ok do Eduardo nomeando o alvo.
- **W3:** é mudança de cálculo e depende da medição do Luan.
- **iOS:** os textos técnicos (W6) e a foto presa em "Lendo anexo…" (W9) estão nos arquivos da sessão principal.
- **Decisões do Roberto:** as 22 perguntas acima. A W10 depende da pergunta 6 (§2c).
- **Conferências que pedem teste rodando:**
  - a lista de compras do cardápio na tela;
  - o "xícara" na foto de arroz e feijão;
  - as fotos do corpo e a reavaliação ligadas no build atual.
- **Segurança:** o export do grupo tem chaves de API, um telefone e um link de formulário colados na conversa. Convém trocar as chaves que aparecem lá.
