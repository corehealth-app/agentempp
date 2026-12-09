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

## Números do inventário

São **913 itens**: 404 bugs, 191 regras, 151 pedidos, 86 decisões, 50
elogios, 30 "já corrigido" e 1 outro. 647 itens são do agente do WhatsApp, 51
do app, 56 do cadastro e o restante da conversa geral ou do painel.

Estado de cada item no app em 09/12/2026:

| Estado | Itens | O que quer dizer |
|---|---:|---|
| já certo no app | 292 | O Flow já faz como pedido. |
| corrigido nesta branch | 4 | P10-001, P10-002, P06-093 e P10-039, com golden da frase exata. |
| erro no app | 55 | Ainda erra. 31 são de leitura de foto (W9, congelada para o Luan), 17 de estimar em vez de bloquear (W3), 3 de cálculo com pendência já no doc (W13), 2 da agenda de reavaliação (W14), 1 de texto técnico no iOS (W6) e 1 de "Flow indisponível" (W12). |
| diferença do WhatsApp | 204 | Por contrato ou decisão. Por código: W2 35, W7 33, W3 26, W11 24, W5 22, W1 21, W9 15, W4 8, W14 6, W13 4, W6 3, W10 3, W12 2, W8 1, W15 1. |
| confirmar com o cliente | 34 | Sobretudo cálculo pendente (bloco de 14 dias, déficit por fome, déficit só depois do fechamento, §2c) e escopo (o Flow monta dieta, treino e lista de compras?). |
| não se aplica | 157 | Só valia para o transporte WhatsApp ou para o painel, é comercial, ou foi substituído por decisão posterior. |
| fora da conversa | 167 | Cadastro, perfil, painel e assinatura. |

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
- Servidor: versão nova das seções (v4), com os textos do card do WhatsApp sem
  emoji. Por exemplo: "Consumido 1.407 de 1.843 kcal (76%)", "Restam 436 kcal
  para a meta, só alimentação", "Exercício 467 kcal: acelera o processo, não
  libera comer mais", "Proteína 102 de 149 g (69%)", "Bloco 7.700: 3.120 de
  7.700 kcal (41%)". Sem data ISO; o dia é "hoje", "ontem" ou "terça, 5 de nov.".
- App: leitor da v4 e cada seção como um balão do Flow, na ordem registro →
  dia/bloco → comentário. O app hoje guarda o texto do servidor byte a byte, o
  que facilita a troca, mas o leitor precisa de versão nova e de um build.
- Motor: nada; os números vêm de `loadOfficialDailyState`.

**Medir:** um golden da v4 com o card de 20/05 (consumido 1.407, meta 1.843,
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

**Muda:** no servidor, na ambiguidade, usar a janela global (como já faz para
foto) e deixar a troca para o lápis.

**Medir:** golden do "jantar 20:13" (P09-074) e do "lanche 23h" (P09-075), sem
`meal_type_required`.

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

**Hoje:** o feedback do registro não sugere, e o lembrete de refeição é opt-in.

**Medir:** um golden do chat livre (`mobile_flow`) depois de um registro, sem
sugestão de refeição.

### Achados que a comparação trouxe além da matriz

- **Foto e texto em seguida viram dois relatos** (P07-071, P07-110, P08-023).
  Exemplo: "2 fatias" digitadas e a foto das mesmas fatias contaram 4. O app
  trata cada envio como relato novo. Plano: no servidor, juntar texto e foto do
  mesmo prato enviados em até 2 minutos num relato só, com a quantidade escrita
  prevalecendo (decisão de 16/05). Medir com o golden das 2 fatias.
- **Duas atividades na mesma mensagem** (P08-052, P08-067: "40 min de
  musculação e 18 min de bike"). No WhatsApp a bike sumia. No app a mensagem
  fica como pergunta, porque a gramática de treino trata atividade mista como
  não pronta (`conversation-workout-report-parity.md`). Aceitar várias
  atividades exige migration, e fica no plano.
- **Cálculo com pendência já declarada no doc** (W13): o bloco de 14 dias para
  ganho de massa e manutenção (§2d, P06-100, P07-019, P08-079), o corte de IMC
  "menor que 25" (P05-038/039) e o déficit por fome, em que "muita fome = 400"
  foi a frase do Roberto (P07-125). Tudo depende da confirmação dele.
- **Agenda de reavaliação desligada por padrão** (P07-101, P08-055): §3a do
  doc de cálculo.
- **Escopo a decidir** (P03-013, P04-020/072/073, P07-049, P08-089–091): se o
  Flow monta dieta, treino e lista de compras. Hoje o plano alimentar vem da
  equipe.

### W12 a W15

- **W12, latência e áudio:** medidos na Entrega 0 do plano de fluidez.
- **W13, cálculo:** cada fórmula ditada no grupo foi conferida com o
  `docs/CALCULO-MPP.md` no inventário. P09-053 (zerar o crédito do bloco no dia
  com refeição faltando) e P06-003 (déficit-base e excedente) estão no §2b/§2c.
- **W14, cadastro:** fica fora da conversa.
- **W15, duplicidade:** cada envio do app é idempotente. Duas mensagens com o
  mesmo alimento gravam duas vezes, por design, e o W5 cobre o caso "corrige ou
  adiciona?".

## Pendências explícitas

- **W1, W2, W4, W5 e W7:** exigem um contrato novo entre o servidor e o iOS, e
  um build. Não cabem num ajuste de servidor sem quebrar o leitor atual.
- **W3:** é mudança de cálculo e depende da medição do Luan.
- **W6, parte do iOS:** os arquivos estão com outra sessão (Entrega 1).
- **W9:** depende do Luan e da outra sessão.
- **W10:** depende da confirmação do Roberto sobre o §2c.
- **Segurança:** o export do grupo tem chaves de API, um telefone e um link de
  formulário colados na conversa. Convém trocar as chaves que aparecem lá.
