# Build de avaliação pelo cabo

Como gerar e instalar no iPhone o build de avaliação do Performe AI (conversa
nova do Flow ligada), reconstruído em 08/12/2026 a partir dos builds 82–93
que ficaram em `/private/tmp/performe-*`.

## Por que o build do Xcode "puro" não basta

O `Info.plist` do repositório só traz origem da API, Supabase, RevenueCat e
push. A conversa nova e o resto do runtime de avaliação dependem de chaves que
o produtor do build grava no `Info.plist` do app assinado:

| Chave | Valor no build 93 | O que liga |
|---|---|---|
| `PERFORME_FLOW_COMMAND_RUNTIME` | `neutral_intake_v1` | conversa nova (intakes) |
| `PERFORME_CURRENT_CLINICAL_RUNTIME` | `current_clinical_v1` | família clínica atual |
| `PERFORME_CURRENT_CLINICAL_QA_BINDING` | dicionário (abaixo) | amarra o app a UM deploy de preview do BFF |
| `PERFORME_TODAY_ENERGY_REPRESENTATION` | `field_availability_v1` | energia do dia v4 |
| `PERFORME_TRAINING_EXECUTION_RUNTIME` | `completion_v1` | execução de treino |
| `PERFORME_MOBILE_API_ORIGIN` | URL do deploy de preview do BFF | servidor do app |
| `PERFORME_SUPABASE_URL` | `https://xitugspwfxkcluxvrdeg.supabase.co` | staging |

O vínculo de QA (`App/CurrentClinicalQABinding.swift`) precisa de: `origin`
(igual à origem da API, `*.vercel.app`), `deployment_id` (`dpl_…`),
`project_id` (`prj_NTrnUNFXfmddMuci3VWjalfAoejW`), `source_manifest_sha256`
(hash do pacote de código enviado à Vercel), `receipt_sha256` (hash do recibo
`app-READY.json` do deploy) e `region` = `gru1`. Sem ele, ou com qualquer campo
fora do formato, o app cai para o runtime antigo.

## Script

`scripts/mobile/qa-cable-build.py`. Nenhuma chave fica no script nem no
repositório: ele copia as chaves `PERFORME_*` de um build anterior já
assinado (por padrão, o mais novo em `/private/tmp/performe-*`).

Só mudança no app (o servidor continua o mesmo deploy):

```bash
python3 scripts/mobile/qa-cable-build.py --out /private/tmp/performe-qa-cabo --install
```

Com um deploy de preview novo do BFF (o deploy em si exige autorização
explícita do Eduardo e segue `docs/mobile/bff-region.md`):

```bash
python3 scripts/mobile/qa-cable-build.py --out /private/tmp/performe-qa-cabo \
  --bff-ready <app-READY.json> --bff-deployment <app-DEPLOYMENT.json> \
  --bff-attempt <ATTEMPT.json> --install
```

O script:

1. parte do `Info.plist` do repositório e copia as chaves `PERFORME_*` do
   build anterior;
2. com recibos novos, troca a origem da API e monta o vínculo de QA (confere
   `READY`/`PASS`, projeto do BFF, `gru1`, deploy sem `target`);
3. roda `xcodebuild archive` em Release, assinatura de desenvolvimento da
   equipe do build anterior, bundle `com.performeai.app.dev.k6942zjtv6`,
   `FlowReminders.entitlements` e push de desenvolvimento;
4. confere assinatura, versão e que as chaves chegaram ao app, grava
   `ARCHIVE<n>-VERIFIED.json` e apaga o `Info.plist` gerado;
5. com `--install`, instala por `xcrun devicectl device install app` no iPhone
   do Eduardo (`00008110-001649510208401E`).

A pasta `--out` precisa ficar fora do repositório.

## Estado em 08/12/2026

- Último build encontrado: **93** (04/12), fonte `d4484c08`, amarrado ao
  deploy de preview do BFF `dpl_BoEW6JSGMxwkgMxkjS8PQqYfufzo` (gru1),
  instalado no iPhone pelo cabo e também enviado ao TestFlight.
- Os builds 89–92 eram amarrados a `dpl_EBTU6UYs7JTgycTg9HXzSjRSNVMs`.
- Ligar a gravação das fotos reais (`vision_readings`) exige um build novo
  amarrado a um deploy do BFF publicado a partir de
  `claude/performe-vision-observability` (ou de branch que a contenha).
