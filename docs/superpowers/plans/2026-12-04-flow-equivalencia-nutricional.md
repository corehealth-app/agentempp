# Flow do Performe AI — plano de equivalência nutricional

Atualizado em 4 de dezembro de 2026.

> **Execução técnica.** Usar a habilidade `superpowers:executing-plans` para implementar e verificar as etapas abaixo. A auditoria de homologação registra a evidência de cada caso.

**Objetivo** — Reconhecer alimentos e preparações em linguagem comum, calcular porções com referências verificáveis e manter a conversa ligada ao registro até a confirmação, a edição e a persistência no diário.

**Arquitetura** — O Flow separa a descrição observada, o que a pessoa consumiu e a referência usada no cálculo. A visão ou a interpretação de texto e áudio identifica itens e dúvidas. O servidor qualifica a referência, calcula pela quantidade aplicável e grava com o vínculo já usado para respostas, recibos e edições.

**Tecnologia** — iOS em SwiftUI, API móvel e processador de mídia em TypeScript, catálogo e diário no Supabase, modelos de visão via OpenRouter.

**Evidência de partida** — [Auditoria da leitura](/Users/eduardohenrique/Documents/Codex/2026-11-10/quanto-tempo-para-para-enviar-a/output/Performe_AI_Auditoria_Leitura_2026-12-04.md) e [comparativo de modelos](/Users/eduardohenrique/Documents/Codex/2026-11-10/quanto-tempo-para-para-enviar-a/output/Performe_AI_Comparativo_Visao_2026-12-03.md).

## Decisão aprovada

A correspondência literal do nome vira uma forma de encontrar uma referência. O nome que a pessoa escreveu ou que o Flow identificou continua no chat e no diário, inclusive quando o cálculo usa uma referência com outra grafia. O cálculo guarda a referência ou composição e indica quando o resultado é estimado.

1. **Interpretar a refeição.** Identificar separadamente o alimento, o preparo, a porção e a quem ela pertence. Dar prioridade ao que a pessoa confirmou e a um rótulo compatível com o produto e a unidade. Tratar peso inferido pela visão como estimativa editável.
2. **Buscar uma referência equivalente.** Selecionar candidatos por sinônimos, nomes regionais e semelhança do nome. Aceitar a referência quando a identidade, o preparo e os qualificadores relevantes são compatíveis. Bife frito, bife grelhado e batata frita em rodelas têm critérios de aceitação distintos. A revisão com a matriz de alimentos define os limites de aceitação.
3. **Calcular pela composição identificável.** Em pratos mistos sem referência compatível, usar os componentes e as quantidades sustentados pela imagem ou pelo relato. Recheio já incluído no peso de um salgado entra uma vez. Quando a composição for parcial, deixar a parte pendente explícita.
4. **Perguntar só o que falta.** Perguntar pelo ingrediente, preparo, quantidade ou porção cuja confirmação muda o cálculo ou o que pode ser registrado. Preservar os itens e as informações já obtidos. Se os itens confirmados já puderem ser registrados, completar o mesmo registro quando a pessoa responder. Para uma foto ilegível, pedir outra foto ou uma descrição.

Calorias, macros e totais vêm das referências e do cálculo do servidor. Cada estimativa guarda a origem, o item ou componente correspondente e a quantidade usada. Os números do diário preservam as regras vigentes de metas oficiais, créditos consolidados, proteção clínica e saldo alimentar.

## Estado da entrega

| Conferência | Evidência |
|---|---|
| Moqueca | A API de homologação confirmou o vínculo com a foto, uma porção informada de 220 g, um almoço de 221,1 kcal e o mesmo recibo na repetição técnica. |
| Acarajé | A foto original passou na revisão `130e3062`, reconheceu os grupos visíveis e abriu a pergunta sobre qual prato foi consumido. O cadastro após a resposta ainda precisa ser comprovado. |
| Foto ilegível | O controle em homologação pediu outra foto ou uma descrição e manteve o diário sem lançamento. |
| Cuscuz | A revisão `fd0d7b7e` registrou 120 g e 136,2 kcal após a resposta vinculada à foto. A revisão `101181fd` registrou 100 g e 113,5 kcal no relato por texto que falhou na rodada anterior. Em ambos os casos, a repetição retornou o mesmo recibo. |
| Açaí | A revisão `fd0d7b7e` perguntou quais dos alimentos da foto foram consumidos e manteve o diário vazio. Falta provar a resposta vinculada e a inclusão dos acompanhamentos consumidos. |
| Código e aparelho | A revisão `fd0d7b7e` passou 3.125 testes de conversa, 92 do provedor, 137 da API móvel recompilada e a verificação SQL da porção vinculada. A homologação física mais recente observou o build 93. |

## Etapas

### 1. Preservar o avanço e fechar o cuscuz no fluxo real

**Pontos do código** — `packages/providers/src/vision/gemini.ts`, `apps/admin/src/lib/mobile-api/conversation-intake-router.ts`, `apps/admin/src/lib/mobile-api/conversation-meal-materialization.ts`, `apps/admin/src/lib/mobile-api/conversation-meal-photo-caption.ts`, `apps/admin/src/lib/mobile-api/conversation-meal-continuation-read-contracts.ts` e a migração local `20261204174400_conversation_identified_photo_portion_question.sql`.

- [x] Revisar o diff local e reaproveitar os testes já concluídos. Reexecutar os testes das partes que mudarem.
- [x] Aplicar a migração em homologação após conferir o destino e a compatibilidade com as respostas antigas.
- [x] Enviar a foto da cuscuzeira na conta de QA. Conferir a pergunta específica de quantidade, responder 120 g e, se necessário, indicar a refeição. Exigir um único item de 120 g, 136,2 kcal quando a referência usada for TACO4:533 e o mesmo recibo na repetição técnica. Conferir a mesma refeição no diário e no servidor.

**Evidência de homologação** — Revisão `fd0d7b7e` com BFF e processador temporários. A foto sem legenda resultou numa pergunta de quantidade vinculada ao cuscuz de milho. Após informar 120 g e selecionar almoço, a API gravou um único item de 136,2 kcal, com o mesmo recibo e identificador em Alimentação após repetição técnica. O banco confirmou a quantidade declarada e um único efeito. O almoço sintético foi desfeito e os anexos descartados. A leitura chegou a 14,04 s com upload e fila. O ensaio completo levou 77,66 s com duas respostas e consultas de conferência. O teste no iPhone pertence à etapa 5.

### 2. Generalizar a resolução nutricional

**Pontos do código** — `packages/agent/src/meal-pipeline.ts` e `apps/admin/src/lib/mobile-api/conversation-meal-materialization.ts`. Reaproveitar a resolução compartilhada e o cálculo vigente. Testar com registros reais do catálogo.

- [ ] Consolidar a lista de candidatos e o critério de aceitação por identidade, preparo e composição. Reservar semelhança textual para encontrar candidatos. Cada candidato aceito precisa de uma referência verificável.
- [ ] Aplicar a mesma resolução a foto, texto e áudio. Preservar o nome observado, a unidade e a quantidade. Quando a referência for comparável, guardar a origem e indicar a estimativa.
- [ ] Verificar combinações que somam componentes identificados e preparos que precisam de uma pergunta. Cobrir batata de 80 g em rodelas, bife frito versus grelhado, presunto, queijo de tipo incerto, pastel, quibe recheado e frutas com variações de nome. Comparar os valores com as referências oficiais previamente anotadas.

**Verificação local da busca e do cálculo** — A consulta ao catálogo de homologação confirmou as linhas de mandioca, batata inglesa e cará cozidos e de cuscuz de milho cozido com sal. A materialização e o cálculo local passaram a usar a mesma janela de candidatos. Os testes em foto e texto conservam o nome de entrada e o identificador da referência oficial. Similaridade baixa, um ingrediente com nome curto e um preparo com sal cobrem os desvios que faziam o cálculo rejeitar uma referência já aceita. Os negativos preservam espécie, fritura, adições e meio de cozimento. Ainda falta rodar a bateria completa no candidato em homologação.

**Homologação por texto na revisão `f39db2aa`** — Três de quatro envios passaram de ponta a ponta. Mandioca fervida, batata inglesa cozida em água e cará fervido preservaram o nome, a porção de 100 g e as referências 286, 248 e 259, respectivamente. Cada caso persistiu uma única vez e a repetição devolveu o mesmo recibo. O relato de cuscuz fervido com sal falhou na interpretação, com diagnóstico `reference_binding` no log da API. A repetição conservou uma única tentativa e zero lançamentos. O teste local da referência nutricional desse relato passou. É necessário corrigir e repetir a interpretação em homologação antes da liberação.

**Reteste do cuscuz por texto na revisão `101181fd`** — A frase “No almoço, comi 100 g de cuscuz de milho fervido com sal.” gerou um item de 113,5 kcal com a referência 676, TACO4:533. A API e o diário mostraram um único lançamento e a repetição retornou o mesmo recibo. O banco confirmou uma tentativa semântica no novo envio. A reapresentação do identificador anterior, já em reconciliação, manteve zero lançamentos. Os testes do intérprete verificaram a recomposição literal em texto e transcrição, com uma chamada ao modelo e sem unir alimentos com medidas próprias. O áudio físico e a bateria completa continuam pendentes.

### 3. Completar refeições ambíguas na mesma conversa

**Pontos do código** — `apps/admin/src/lib/mobile-api/conversation-intake-driver.ts`, `apps/admin/src/lib/mobile-api/conversation-meal-continuation-input.ts`, os serviços de continuação e os consumidores do Flow em `apps/ios/BodyFlow/BodyFlow/Features/FlowChat/`.

- [ ] Reusar o vínculo de resposta onde o contrato já permite confirmar quantidade, nome ou tipo de refeição. Para a confirmação de vários itens, usar um contrato aditivo que identifique o envio original e quais itens a pessoa confirmou. Provar leitura dos contratos antigos.
- [ ] Testar o açaí com acompanhamentos opcionais e o acarajé com dois pratos. Uma resposta curta sobre a porção precisa resolver o envio correto e manter os demais itens e dúvidas naquele registro. Testar duas perguntas em aberto e respostas à pergunta errada.
- [ ] Confirmar edição, histórico, repetição técnica e recuperação de uma confirmação perdida. A edição atualiza a mesma refeição. Dois consumos iguais enviados separadamente permanecem dois registros.

**Cenários vinculados fixados antes da execução** — Usar as mesmas fotos já auditadas. A pergunta sobre quem consumiu os itens precisa citar a foto correspondente e manter o diário intacto até a confirmação. Na conta de QA, responder ao açaí com “Comi só 180 g da polpa de açaí sem xarope e 45 g de banana-prata”. Conferir 104,5 e 44,2 kcal pelas referências TACO4:168 e TACO4:182. Conferir que granola e potes não consumidos ficaram fora. Para o acarajé, responder “O meu foi só 80 g do bolinho de acarajé e 30 g de vatapá”. Conferir 217,4 e 76,5 kcal pelas referências UFBA:11438:TABLE_7:AC e TACO4:554. O peso do bolinho exclui o peso do vatapá.

Abrir as duas perguntas juntas, vincular cada resposta à foto correspondente e repetir a confirmação com o mesmo identificador. A resposta da outra foto ou de uma revisão vencida deve manter a pergunta correta aberta. Conferir itens, quantidade declarada, fontes, um único recibo por refeição, reabertura e edição após a confirmação.

### 4. Executar a auditoria completa

- [ ] Reusar a matriz de 100 nomes e as fotos existentes. Fixar os resultados esperados antes de cada execução e acrescentar fotos independentes de pratos brasileiros, regionais, mistos, parecidos e de qualidade variável.
- [ ] Cobrir morango, banana, pastel, bife, presunto, queijo, batata, moqueca de peixe, quibe recheado e acarajé. Incluir cuscuz, açaí, reação a nome ausente do catálogo, foto ilegível, falha temporária, recuperação de anexo, edição e reabertura.
- [ ] Medir separadamente identificação, itens adicionais, omissões, preparo, porção, pergunta, cálculo, persistência, tempo e custo quando disponível. Comparar estratégias nas mesmas imagens. Medir custo e tempo usando o mesmo ponto de início e de fim em cada comparação.
- [ ] Exigir **100% de aprovação na bateria representativa fixa**, zero itens incorretos contabilizados, zero omissões silenciosas de itens identificáveis, zero valores sem base e zero duplicações nessa bateria. Registrar a incerteza legítima e o comportamento esperado em cada cena ambígua. Transformar falhas confirmadas em regressões reproduzíveis.

### 5. Homologar no iPhone e liberar ao Roberto

- [ ] Instalar no iPhone o candidato de distribuição usado para liberação, em homologação e na conta de QA.
- [ ] Conferir câmera, galeria sem legenda, pergunta vinculada, edição, reabertura e os mesmos dados no Flow, em Alimentação e no servidor. Retestar texto e áudio nos caminhos compartilhados e retomar as verificações finais já combinadas.
- [ ] Liberar no TestFlight ao Roberto após a auditoria e o aceite físico. Registrar o build, a evidência, o estado da liberação e o encerramento dos recursos temporários usados na tarefa.

## Aceite da meta

A meta fecha com cada cenário aprovado na bateria, revisão do código, evidência de persistência e ausência de duplicação, validação no iPhone do candidato exato e confirmação da disponibilidade para Roberto no TestFlight. O percentual descreve a cobertura observada na bateria. A auditoria registra separadamente as limitações que uma foto real pode trazer, como porção sem escala e ingredientes escondidos.
