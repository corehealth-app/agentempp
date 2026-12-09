# Revisão de UX: como o app está hoje (08/12/2026)

As capturas estão em `antes/`: iPhone 17, claro e escuro, mais letra grande.
A conversa roda com o servidor sintético dos cenários de Debug; as outras telas
usam os dados de demonstração. Cada problema aponta a entrega que resolve.

## Conversa (tela principal)

| # | Tela | O que está errado | Por que importa | Entrega |
|---|---|---|---|---|
| 1 | 01 vazia | Só "Assistente de IA do Performe". Nada diz o que mandar | Quem chega não sabe por onde começar | 3 (sugestões tocáveis) |
| 2 | 04 enviando | Bolha "Aguardando o Flow…" por 20–28 s; + e microfone cinza | Parece travado; é o "muito lento" do Roberto | 1 (tempo) + 2 (etapas visíveis, campo livre) |
| 3 | 05 salva | Cartão só de texto: números miúdos, comentário longo em letra grande, "Editar item" fora do cartão | O principal (kcal, proteína, quanto falta) se perde | 3 (cartão visual) |
| 4 | 05 salva | Depois da resposta, a mensagem enviada some sob o cabeçalho | A pessoa perde o que escreveu | 3 (rolagem) |
| 5 | 05 salva | "Restam para comida" só aparece dentro de cada cartão, congelado no momento do registro | Não há "quanto falta agora" na tela principal | 3 (faixa "Hoje") |
| 6 | 06 pergunta | A mesma pergunta aparece duas vezes; "Retomar mensagem" só consulta o status | Confunde: parece erro, e o botão não faz o que diz | 2 (uma linha por estado) + 3 |
| 7 | 07 sem internet | Quatro avisos empilhados e dois botões; o texto enviado não aparece; campo travado | Sem conexão, a pessoa não sabe se perdeu a mensagem | 1 (linguagem) + 3 ("Não enviou. Tentar de novo") |
| 8 | 08 pendente | "Aguardando a confirmação factual do original." / "Consultar status original"; foram 3 toques até resolver | Jargão técnico e trabalho manual | 1 (linguagem) + 2 (consulta automática) |
| 9 | 08d entrega incerta | "Registrado" junto com "A entrega está incerta" e "Conexão interrompida" | Mensagens que se contradizem | 2 |
| 10 | 02/03 histórico | Sem separador de dia; "Almoço · 2026-12-06"; "Refeição atualizada" sem detalhe | Difícil achar o que comeu ontem | 1 (datas legíveis) + 3 |
| 11 | 10 anexar | Menu "Tirar foto / Galeria / Selecionar áudio" cobre a linha de baixo; ~5 toques até enviar uma foto | Foto é o caminho mais usado e o mais lento | 3 (câmera direta) |
| 12 | 12/12b foto | "Enviando…" e depois "Aguardando o Flow…", sem dizer que está lendo a foto | Espera longa sem sinal de progresso | 2 (etapas) + 2B (leitura mais rápida) |
| 13 | arrastar para atualizar | 4 puxadas rápidas deixaram a conversa em branco, com o campo cinza, sem voltar | Possível defeito (causa não confirmada) | 1 (investigar e corrigir) |
| 14 | letra grande | Bolhas crescem, mas título e abas não; o cartão fica muito longo | Acessibilidade irregular | 3 e 4 |

## Navegação e outras telas

| # | Tela | O que está errado | Entrega |
|---|---|---|---|
| 15 | 09 "Mais" | Seis itens escondidos; "Conversas anteriores" quebra em 2 linhas; Perfil, Resumo e Histórico abrem dentro da aba ativa (a Jornada continua destacada) | 4 (o menu "Mais" some) |
| 16 | 24 Resumo do dia | Título "Hoje" com data de outro dia; mostra "731 kcal restam" junto com "Excesso alimentar 17 kcal"; botão de celular sem rótulo | 4 (dados da demo a conferir: a contradição pode ser só da demo) |
| 17 | 20 / 21 Alimentação e Treino | Cada uma com um estilo de erro diferente (centralizado com ícone × alinhado à esquerda) e fora do padrão visual | 4 (mesmo visual) |
| 18 | 25 Histórico | Na demo, mostra outra fonte de dados ("Arroz integral sintético…"), não as refeições da conversa | 4 (o histórico vai para a Jornada) |

## Medidas da tela atual

- **Toques para registrar uma foto:** cerca de 5 (+, Tirar foto, disparar, usar a foto, enviar).
- **Toques para resolver um pendente:** 3, todos de consulta manual.
- **Termos técnicos que aparecem na tela:** "original", "relato", "factual" e "status" (telas 07, 08 e 08b).
- **Avisos ao mesmo tempo, sem internet:** 4.

## Limites desta revisão

- Alimentação e Treino aparecem com o erro "indisponível", porque a demo não
  lê dados do servidor. O visual com dados vem na galeria da Entrega 4.
- A câmera real, o formulário "Responder ao Flow" com quantidade e a
  paginação "Carregar relatos anteriores" não foram capturados.
