# Leitura de foto do Flow: melhorias só na interpretação da IA

18/12/2026 · Thiago, a pedido do Luan e do Eduardo · Branch `thiago/vision-interpretation`, criada a partir de `claude/performe-vision-correcoes-luan` (commit `22a8b3af`, 11/12)

## 1. Intenção

O Performe AI registra refeições por foto. Hoje a leitura da foto é a origem de quase todos os problemas que o Roberto e o time veem:
- o app pergunta "quanto você comeu?" em fotos óbvias (79% das leituras da bateria de 08/12);
- o mesmo prato sai com nomes diferentes a cada envio, e por isso com kcal diferentes (açaí de 684 a 1.623 kcal);
- o modelo chuta gramas absurdas (banana de 0 a 3.000 g).

Na segunda-feira, 21/12, o time testa o app. Se estiver bom, o Luan e o Eduardo apresentam ao Roberto. O objetivo deste trabalho é que, até lá, a leitura de foto pergunte só quando precisa e entregue nomes e gramas estáveis e plausíveis, **com números que provem isso**.

## 2. Objetivos, fora do escopo e o que não pode acontecer

**Objetivos**
- Perguntas de porção em no máximo 25% das leituras da bateria.
- Variação de kcal entre envios da mesma foto de no máximo 15% (média dos casos).
- Zero erros de leitura na bateria.
- Latência mediana da leitura no máximo 2 s acima da de hoje (cerca de 6 s).
- Cada melhoria medida contra a de hoje, na mesma bateria e no mesmo ambiente.

**Fora do escopo (decisão do Luan e do Thiago)**
- O cálculo: busca no catálogo, `calcMealMacros`, referências TACO, regras de composição. Ou seja, a correção 2 do Eduardo (escolhedor de candidatos do catálogo) **não** entra.
- A conversa, as perguntas e a gravação no diário (BFF, materialização).
- Trocar o modelo principal, criar gabarito com pratos pesados, reestruturar a resposta em campos (alimento base, preparo, unidades).
- O app iOS. Nada aqui exige build novo do iPhone.

**O que não pode acontecer**
- Gravar em diário de usuário real durante os testes.
- Mudar o endereço que o app (TestFlight) usa, ou o deploy de produção do projeto de staging, sem o OK do Eduardo.
- Dobrar o tempo de resposta da foto.
- Esconder valor original: toda grama ajustada guarda o valor que o modelo deu.

## 3. Como funciona hoje (onde mexemos)

Foto → BFF → worker de mídia (`apps/admin`, projeto Vercel `agentempp-media-worker-staging`) → `GeminiVision` em `packages/providers/src/vision/gemini.ts`:
1. `classify`: uma palavra (meal, body, scale, nutrition_label, equipment, other).
2. `analyzeMeal(..., 'conversation')`: devolve `items[{name, quantity_g_estimate, confidence}]`, `meal_context`, `nutrition_label_visible`, `shared_preparation`, `personal_portion_scope`.
3. Pós-processamento no mesmo método: deduplica, troca nomes por regex e **zera a confiança de todos os itens se `personal_portion_scope` não for `single`**.

O resultado segue para o BFF e o cálculo, que não mudam.

Modelo efetivo: `google/gemini-3.8-flash` via OpenRouter. A config do banco ainda diz `gemini-2.5-flash` e é trocada no código.

O prompt atual se contradiz: o exemplo "formato exato" tem só 3 campos, e o campo da porção só aparece num acréscimo no fim. Isso explica o modelo omitir `personal_portion_scope` em 63% das respostas.

## 4. Abordagens consideradas

**Para medir**
- **Escolhida:** um deploy de *preview* temporário no projeto do worker, com uma rota de teste. A chave do OpenRouter e a do Supabase são Secret na Vercel (não dá para ler o valor) e só ficam disponíveis do lado do servidor. Decisão do Thiago, com qualquer chave; foi escolhida a do worker.
- Descartada para agora: testar o app inteiro pela API do BFF. Exige conta de QA e mede pior a variação. Fica para a validação final (seção 7, etapa 6).

**Para reduzir erro e instabilidade na leitura**
- **A. Dois modelos diferentes leem a mesma foto em paralelo; o código compara.** Escolhida. Os erros são independentes de verdade, a latência não soma e o custo continua baixo.
- **B. Mesmo modelo duas vezes, com seed ou temperatura diferentes.** Descartada: os dois erram parecido, e com temperatura 0 e seed fixa as leituras saem idênticas.
- **C. Duas leituras + uma terceira chamada "juiz" que vê a foto e as duas respostas.** Fica como **teste extra**, só quando A e B discordam. Entra em produção apenas se a medição mostrar ganho que compense os 5 a 7 s a mais.

## 5. O desenho

Tudo dentro de `packages/providers/src/vision/` (leitura e saída da IA), cada parte atrás de uma chave de ambiente **desligada por padrão**, no mesmo padrão de `VISION_STRICT_MEAL_CONTRACT`.

### 5.1 Prompt consertado + formato obrigatório (correção 1 do Eduardo)
- Usar o contrato estrito que já existe na branch (`strict-json-schema-v1`: `response_format: json_schema`, `personal_portion_scope` obrigatório, um reenvio, seed e `top_p` fixos). Chave: `VISION_STRICT_MEAL_CONTRACT=true`.
- Reescrever o exemplo "formato exato" do prompt para incluir **todos** os campos do Flow, eliminando a contradição.
- Os prompts versionados no banco (`loadVisionConfig`), se houver, não podem reintroduzir a contradição. Conferir de onde o prompt efetivo vem antes de editar.

### 5.2 Nome padrão
- Acrescentar ao prompt a lista de nomes padrão dos pratos e alimentos comuns que mais variaram na bateria (açaí, feijoada, biryani, moqueca, quibe, cuscuz, pão de queijo, ovo, arroz, feijão, banana, maçã).
- Aplicar, **na saída da IA**, o dicionário de sinônimos que o Eduardo já montou (pacote de 11/12, `04-sinonimos-e-equivalentes.json`, e o que existir na branch). Só a parte "nome → nome padrão". A parte "nome → linha do catálogo" é cálculo e fica fora.
- O nome original do modelo é preservado num campo de observação.
- Chave: `VISION_CANONICAL_NAMES=true`.

### 5.3 Faixa de gramas na saída da IA (correção 3 do Eduardo)
- Usar `applyVisionGramsRange` de `packages/agent/src/vision-grams-range.ts` (v2). Hoje só a bateria chama. Passa a ser aplicada no fim de `analyzeMeal`, antes de devolver os itens.
- Fora da faixa: limita ao teto ou ao mínimo, marca "ajustado" e guarda o valor original. Gramas 0 ou ausentes não são tocadas (significam "pergunte a porção").
- Se `providers` não puder depender de `@mpp/agent`, mover o módulo para `providers` ou para um pacote comum. Decisão do construtor, sem mudar a tabela de faixas.
- Chave: `VISION_GRAMS_RANGE=true`.

### 5.4 Leitura dupla (abordagem A)
- `analyzeMeal` dispara duas leituras **em paralelo**: o modelo principal (Gemini 3.8 Flash) e um segundo modelo, configurável por `VISION_SECOND_READER_MODEL`. Chave: `VISION_DUAL_READ=true`.
- Os dois passam por 5.1 a 5.3 antes da comparação.
- Comparação item a item, pelo nome padrão (5.2):
  - **Concordam** (mesmo nome padrão nas duas): fica um item, gramas = média, confiança = a menor das duas.
  - **Só um dos modelos viu o item** ou **nomes diferentes para a mesma região**: o item fica com confiança abaixo do limiar (0,6), o que já faz o app perguntar.
  - **Gramas muito diferentes** (uma mais que o dobro da outra): o item fica com confiança abaixo do limiar.
  - `personal_portion_scope` divergente: **medir as duas regras e escolher pelo número** (decisão do Thiago, 18/12).
    - **Cautelosa:** vale o mais cuidadoso (`unclear` > `shared` > `multiple` > `single`), e o app pergunta.
    - **Confiante:** vale o modelo principal (Gemini), e a divergência só fica registrada.
    - Fica a cautelosa se mantiver perguntas de porção ≤ 25% na bateria completa; senão, a confiante. As duas regras são níveis separados na medição (4a e 4b).
- Se um dos modelos falhar ou estourar o tempo, segue com o outro sozinho, como hoje. A leitura dupla nunca pode transformar sucesso em erro.
- Escolha do segundo modelo **pela medição**: rodar a bateria com `anthropic/claude-sonnet-5.5` e com `openai/gpt-6.2-sol` (comparativo de 03/12) e ficar com o que atingir os critérios com menor latência e custo.

### 5.5 Juiz na discordância (abordagem C, teste extra)
- Só na bateria, atrás de `VISION_DUAL_READ_JUDGE=true`. Quando há discordância em 5.4, uma terceira chamada recebe a foto e as duas leituras e devolve a leitura final no mesmo formato.
- Vai para o app só se a medição mostrar ganho claro sobre A e se o tempo extra for aceito pelo Luan.

### 5.6 Registro
- Cada leitura grava as duas respostas brutas, o modelo de cada uma, o resultado da comparação e o que foi ajustado, usando o registro de observabilidade que já existe na branch (`vision-reading-recorder.ts`, tabela `vision_readings`), quando `VISION_OBSERVABILITY_ENABLED=true`.

## 6. Como medir

- **Rota de teste temporária** no `apps/admin` (worker), presente **só** no deploy de preview e removida depois:
  - recebe uma foto e um nível;
  - roda a mesma leitura e o mesmo cálculo da bateria (`packages/inngest-functions/scripts/vision-observability/battery.ts`, com cliente só de leitura);
  - devolve linhas no formato `vision_reading.v1`.
- **Proteção:** só aceita chamadas com um código que existe apenas nesse deploy (variável passada no `vercel deploy`, sem gravar no projeto). É chamada pelo `vercel curl`, que passa pela proteção da Vercel. Nunca grava em diário.
- **Script local:** manda as fotos da bateria de 08/12 (`pacote-luan-bateria-2026-12-08/photos`) e monta o relatório com o `summary.ts` que já existe.
- **Níveis, cumulativos:**
  - 0 = hoje
  - 1 = 5.1
  - 2 = + 5.2
  - 3 = + 5.3
  - 4 = + 5.4 (com cada candidato a segundo modelo)
  - 5 = + 5.5
- **Ordem:** subconjunto de 6 pratos (açaí, feijoada, biryani, moqueca, acarajé, ovo) com 3 repetições por nível. Depois as 36 fotos com 10 repetições, só nos níveis que passaram.
- **Teto:** US$ 10 de gasto total, conferido no relatório de custo do OpenRouter.
- **No fim:** apagar o deploy de preview e confirmar que sumiu.

## 7. Ordem de execução e critério para ligar

1. Deploy de preview com a rota de teste; medir o nível 0 e confirmar que reproduz a bateria de 08/12 (mesma ordem de grandeza).
2. Implementar 5.1 a 5.3, com testes escritos antes, e medir os níveis 1 a 3.
3. Implementar 5.4 e medir com os dois candidatos a segundo modelo.
4. Medir 5.5 como teste extra.
5. Relatório no grupo, com a tabela por nível e a recomendação de quais chaves ligar.
6. **Com o OK do Eduardo:** publicar no staging com as chaves aprovadas e validar ponta a ponta com 5 ou 6 fotos pela API (conta de QA).

Uma parte só é ligada se, na bateria completa, atingir todos os objetivos da seção 2 sem piorar nenhum caso que hoje está estável (as maçãs).

## 8. Restrições e dependências

- **Prazo:** motor até sábado, 19/12, à noite. A interface vem depois, em outro documento.
- O Thiago trabalha sem Mac nem iPhone. Tudo aqui é servidor.
- Os projetos da Vercel são do Eduardo (time `gestao-9664s-projects`). O `CLAUDE.md` do repositório exige **autorização explícita do Eduardo para qualquer deploy**, preview incluído. O deploy de preview foi liberado pelo Eduardo em 18/12 (OK repassado pelo Thiago). Ligar no staging, ou seja, o deploy de produção do projeto de staging ou a troca do endereço que o app usa, precisa de um segundo OK.
- Nunca usar `scripts/deploy.sh` (é a produção antiga) nem tocar no Supabase de produção antiga (`xuxehkhdvjivitduarvb`). O staging é `xitugspwfxkcluxvrdeg`.
- **Chave do worker:** a documentação de 13/11 (`docs/mobile/conversation-media-worker.md`, R117) registra que o pagador dela não estava confirmado. O Thiago decidiu usá-la para os testes.
- O deploy do worker é feito pelo CLI, a partir da raiz do repositório (Root Directory `apps/admin`, Node 22). O projeto não está ligado ao GitHub.

## 9. Decisões tomadas pelo Thiago na revisão (podem ser contestadas)

- **Nível 0** = esta branch com todas as chaves desligadas. Antes de medir, conferir que o código do caminho da foto é o mesmo do deploy de staging atual. Ele deve reproduzir a bateria de 08/12 na mesma ordem de grandeza (perguntas de porção perto de 79%, mesmos pratos instáveis).
- **Os níveis do `battery.ts` (`--correcoes 0..3`) não são usados como estão.** A rota de teste usa os níveis da seção 6. O escolhedor de catálogo (correção 2) não fica ligado em nenhum nível, e a faixa de gramas é aplicada na leitura, não no cálculo.
- **Nome padrão × cálculo:** trocar o nome muda a linha que o cálculo encontra. Por isso, cada nome padrão novo é conferido contra o catálogo de staging (`search_food_trgm`), e só entra se cair numa linha igual ou mais adequada que a dos nomes que ele substitui. O dicionário base é o `VISION_FOOD_SYNONYMS` da branch (`packages/agent/src/vision-catalogue-choice.ts`), só a parte nome → nome. O `VISION_CATALOGUE_EQUIVALENTS` (nome → linha) não entra.
- **Segundo modelo e contrato estrito:** o pedido é adaptado por modelo (o Claude não aceita `seed` e pode recusar `top_p` com `temperature` juntos). Antes da bateria, cada candidato passa por um teste de 1 foto. Um candidato que não devolver o formato válido nesse teste é descartado.
- **Registro (5.6):** cabe no esquema atual (`calls` e campos jsonb de `vision_readings`). Sem migration. Na bateria, os detalhes vão para o JSONL.

## 10. Fica a critério do construtor

- Nomes exatos das chaves de ambiente e dos arquivos novos.
- Onde mora o dicionário de nome padrão (código ou JSON) e o formato da lista no prompt.
- Detalhe da comparação por "região" quando os dois modelos usam nomes diferentes para o mesmo alimento.
- Formato do relatório, desde que mostre por nível e por prato: kcal mínimo–máximo, rótulos distintos, % que pede porção, erros, latência e custo.
