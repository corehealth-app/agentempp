#!/usr/bin/env python3
"""Build de avaliação (QA) do Performe AI para instalar pelo cabo.

Reconstrói o processo que gerou os builds 82–93: parte do Info.plist do
repositório, copia as chaves `PERFORME_*` de um build anterior já assinado
(nenhuma chave fica neste arquivo nem no repositório), aponta para o BFF de
preview certo e gera um archive Release assinado com a equipe de
desenvolvimento. Com `--install`, instala no iPhone pelo cabo.

Dois modos:

* Sem `--bff-ready`: reaproveita origem e vínculo de QA do build anterior.
  Serve para mudanças só do app (o servidor continua o mesmo).
* Com `--bff-ready <app-READY.json>` (+ `--bff-deployment`, `--bff-attempt`):
  amarra o build a um deploy de preview NOVO do BFF. Esse deploy exige
  autorização explícita do Eduardo (CLAUDE.md); este script não faz deploy.

Ver docs/mobile/qa-build-cabo.md.
"""

from __future__ import annotations

import argparse
import glob
import hashlib
import json
import os
import plistlib
import subprocess
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
PROJECT = REPO / "apps/ios/BodyFlow/BodyFlow.xcodeproj"
INFO = REPO / "apps/ios/BodyFlow/BodyFlow/Resources/Info.plist"
STAGING_SUPABASE = "https://xitugspwfxkcluxvrdeg.supabase.co"
BFF_PROJECT = "prj_NTrnUNFXfmddMuci3VWjalfAoejW"
REQUIRED = [
    "PERFORME_MOBILE_API_ORIGIN",
    "PERFORME_SUPABASE_URL",
    "PERFORME_SUPABASE_PUBLISHABLE_KEY",
    "PERFORME_CURRENT_CLINICAL_QA_BINDING",
    "PERFORME_CURRENT_CLINICAL_RUNTIME",
    "PERFORME_FLOW_COMMAND_RUNTIME",
]


def fail(message: str) -> None:
    raise SystemExit(f"qa-cable-build: {message}")


def newest_previous_app() -> Path:
    found = []
    for path in glob.glob("/private/tmp/performe-*/*.xcarchive/Products/Applications/BodyFlow.app"):
        try:
            info = plistlib.loads((Path(path) / "Info.plist").read_bytes())
            found.append((int(info.get("CFBundleVersion", "0")), Path(path)))
        except (OSError, ValueError, plistlib.InvalidFileException):
            continue
    if not found:
        fail("nenhum build anterior encontrado; passe --previous-app")
    return max(found)[1]


def binding_from_receipts(ready_path: Path, deployment_path: Path, attempt_path: Path) -> tuple[str, dict]:
    ready = json.loads(ready_path.read_text())
    deployment = json.loads(deployment_path.read_text())
    attempt = json.loads(attempt_path.read_text())
    if ready.get("health") != "PASS" or ready.get("state") != "READY":
        fail("o deploy do BFF não passou na checagem (app-READY.json)")
    if ready.get("id") != deployment.get("id") or deployment.get("target") is not None:
        fail("recibos de deploy inconsistentes ou deploy de produção")
    if deployment.get("project") != BFF_PROJECT or deployment.get("regions") != ["gru1"]:
        fail("o deploy precisa ser do projeto do BFF de staging, em gru1")
    url = deployment.get("url", "")
    if not (url.startswith("agentempp-mobile-bff-staging-") and url.endswith(".vercel.app")):
        fail("URL de deploy inesperada")
    origin = "https://" + url
    return origin, {
        "origin": origin,
        "deployment_id": ready["id"],
        "project_id": deployment["project"],
        "source_manifest_sha256": attempt["archiveSha256"],
        "receipt_sha256": hashlib.sha256(ready_path.read_bytes()).hexdigest(),
        "region": "gru1",
    }


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--previous-app", type=Path, help="BodyFlow.app de um build anterior (padrão: o mais novo em /private/tmp/performe-*)")
    parser.add_argument("--build", type=int, help="CFBundleVersion (padrão: anterior + 1)")
    parser.add_argument("--out", type=Path, required=True, help="pasta de saída (fora do repositório)")
    parser.add_argument("--bff-ready", type=Path)
    parser.add_argument("--previous-keys", type=Path, help="plist privado com as chaves PERFORME_* e CFBundle* (no lugar de --previous-app)")
    parser.add_argument("--team", help="equipe de assinatura (obrigatória com --previous-keys)")
    parser.add_argument("--bff-deployment", type=Path)
    parser.add_argument("--bff-attempt", type=Path)
    parser.add_argument("--install", action="store_true", help="instalar no iPhone pelo cabo")
    parser.add_argument("--device", default="00008110-001649510208401E")
    args = parser.parse_args()

    os.umask(0o077)
    if args.previous_keys:
        # O macOS apaga arquivos antigos de /private/tmp: sem build anterior,
        # as chaves vêm de um plist privado (fora do repositório) e a equipe
        # de assinatura é informada.
        if not args.team:
            fail("--previous-keys exige --team")
        previous = None
        old = plistlib.loads(args.previous_keys.read_bytes())
    else:
        previous = (args.previous_app or newest_previous_app()).resolve()
        old = plistlib.loads((previous / "Info.plist").read_bytes())
    for key in REQUIRED:
        if key not in old:
            fail(f"o build anterior não tem {key}")
    if old["PERFORME_SUPABASE_URL"] != STAGING_SUPABASE:
        fail("o build anterior não aponta para o Supabase de staging")
    build = args.build or int(old["CFBundleVersion"]) + 1

    info = plistlib.loads(INFO.read_bytes())
    info.update({k: v for k, v in old.items() if k.startswith("PERFORME_")})
    if args.bff_ready:
        if not (args.bff_deployment and args.bff_attempt):
            fail("--bff-ready exige --bff-deployment e --bff-attempt")
        origin, binding = binding_from_receipts(args.bff_ready, args.bff_deployment, args.bff_attempt)
        info["PERFORME_MOBILE_API_ORIGIN"] = origin
        info["PERFORME_CURRENT_CLINICAL_QA_BINDING"] = binding
    if info["PERFORME_CURRENT_CLINICAL_QA_BINDING"]["origin"] != info["PERFORME_MOBILE_API_ORIGIN"]:
        fail("origem do vínculo de QA diferente da origem da API")

    if previous is None:
        team = args.team
    else:
        entitlements = plistlib.loads(subprocess.check_output(
            ["codesign", "-d", "--entitlements", ":-", str(previous)], stderr=subprocess.DEVNULL))
        team = entitlements["com.apple.developer.team-identifier"]

    args.out.mkdir(parents=True, exist_ok=True)
    out = args.out.resolve()
    if REPO in out.parents or out == REPO:
        fail("--out precisa ficar fora do repositório (o Info.plist gerado tem chaves)")
    info_file = out / f"Candidate{build}.private.plist"
    archive = out / f"PerformeAI-staging-b{build}.xcarchive"
    log_path = out / f"archive{build}.private.log"
    info_file.write_bytes(plistlib.dumps(info))
    try:
        with log_path.open("x") as log:
            result = subprocess.run([
                "xcodebuild", "archive", "-project", str(PROJECT), "-scheme", "BodyFlow",
                "-configuration", "Release", "-destination", "generic/platform=iOS",
                "-archivePath", str(archive), "-allowProvisioningUpdates",
                "COMPILER_INDEX_STORE_ENABLE=NO", f"CURRENT_PROJECT_VERSION={build}",
                f"MARKETING_VERSION={old['CFBundleShortVersionString']}",
                f"DEVELOPMENT_TEAM={team}", f"PERFORME_APP_BUNDLE_IDENTIFIER={old['CFBundleIdentifier']}",
                f"INFOPLIST_FILE={info_file}", "CODE_SIGN_ENTITLEMENTS=FlowReminders.entitlements",
                "PERFORME_APNS_ENTITLEMENT=development",
            ], cwd=REPO, stdout=log, stderr=subprocess.STDOUT)
    finally:
        info_file.unlink(missing_ok=True)
    if result.returncode:
        fail(f"xcodebuild archive falhou ({result.returncode}); log em {log_path}")

    app = archive / "Products/Applications/BodyFlow.app"
    subprocess.run(["codesign", "--verify", "--strict", "--deep", str(app)], check=True)
    packed = plistlib.loads((app / "Info.plist").read_bytes())
    if packed["CFBundleVersion"] != str(build) or packed["CFBundleIdentifier"] != old["CFBundleIdentifier"]:
        fail("versão ou identificador do app gerado não conferem")
    for key in REQUIRED:
        if packed.get(key) != info[key]:
            fail(f"{key} não chegou ao app gerado")
    source = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=REPO, text=True).strip()
    dirty = bool(subprocess.check_output(["git", "status", "--porcelain"], cwd=REPO, text=True).strip())
    proof = {
        "build": build, "source": source, "dirty_worktree": dirty,
        "deployment": packed["PERFORME_CURRENT_CLINICAL_QA_BINDING"]["deployment_id"],
        "flow_runtime": packed["PERFORME_FLOW_COMMAND_RUNTIME"], "signature": "verified",
        "app": str(app),
    }
    (out / f"ARCHIVE{build}-VERIFIED.json").write_text(json.dumps(proof, indent=2) + "\n")
    print(json.dumps(proof))

    if args.install:
        subprocess.run(["xcrun", "devicectl", "device", "install", "app", "--device", args.device, str(app)], check=True)
        print(json.dumps({"installed": build, "device": args.device}))


if __name__ == "__main__":
    sys.exit(main())
