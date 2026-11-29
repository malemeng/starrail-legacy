#!/usr/bin/env python3
"""Developer CLI for Starrail Legacy mods (init, validate, pack, install)."""

from __future__ import annotations

import argparse
import json
import os
import pathlib
import re
import shutil
import subprocess
import sys
import zipfile

REPO_ROOT = pathlib.Path(__file__).resolve().parent.parent
SCHEMAS_DIR = REPO_ROOT / "schemas"
ID_RE = re.compile(r"^[A-Za-z_][A-Za-z0-9_.-]*$")

DOMAIN_SCHEMA_MAP = {
    "data/fleet/weapons.json": SCHEMAS_DIR / "domains" / "fleet_weapons.schema.json",
    "data/fleet/ship_systems.json": SCHEMAS_DIR / "domains" / "fleet_ship_systems.schema.json",
    "data/fleet/mount_families.json": SCHEMAS_DIR / "domains" / "fleet_mount_families.schema.json",
    "data/fleet/hulls.json": SCHEMAS_DIR / "domains" / "fleet_hulls.schema.json",
    "data/economy/industry.json": SCHEMAS_DIR / "domains" / "economy_industry.schema.json",
    "data/economy/station_layouts.json": SCHEMAS_DIR / "domains" / "economy_station_layouts.schema.json",
    "data/economy/station_mounts.json": SCHEMAS_DIR / "domains" / "economy_station_mounts.schema.json",
    "data/economy/arms_market.json": SCHEMAS_DIR / "domains" / "economy_arms_market.schema.json",
    "data/events/responses.json": SCHEMAS_DIR / "domains" / "events_responses.schema.json",
    "data/campaign/crisis_rules.json": SCHEMAS_DIR / "domains" / "campaign_crisis_rules.schema.json",
    "data/campaign/sector.json": SCHEMAS_DIR / "domains" / "campaign_sector.schema.json",
    "data/campaign/planet_ports.json": SCHEMAS_DIR / "domains" / "campaign_planet_ports.schema.json",
    "data/campaign/outlaws.json": SCHEMAS_DIR / "domains" / "campaign_outlaws.schema.json",
    "data/campaign/securities_laws.json": SCHEMAS_DIR / "domains" / "campaign_securities_laws.schema.json",
    "data/campaign/orbits.json": SCHEMAS_DIR / "domains" / "campaign_orbits.schema.json",
    "data/campaign/hyperspace.json": SCHEMAS_DIR / "domains" / "campaign_hyperspace.schema.json",
    "data/campaign/glossary.json": SCHEMAS_DIR / "domains" / "campaign_glossary.schema.json",
    "data/society/traits.json": SCHEMAS_DIR / "domains" / "society_traits.schema.json",
}


def default_user_mods_dir() -> pathlib.Path:
    if sys.platform == "win32":
        appdata = os.environ.get("APPDATA") or str(pathlib.Path.home() / "AppData" / "Roaming")
        return pathlib.Path(appdata) / "Godot" / "app_userdata" / "星轨遗产" / "mods"
    if sys.platform == "darwin":
        return pathlib.Path.home() / "Library" / "Application Support" / "Godot" / "app_userdata" / "星轨遗产" / "mods"
    return pathlib.Path.home() / ".local" / "share" / "godot" / "app_userdata" / "星轨遗产" / "mods"


def find_godot_bin(explicit: str | None) -> str | None:
    if explicit:
        return explicit
    env_bin = os.environ.get("GODOT_BIN")
    if env_bin:
        return env_bin
    for name in ("godot", "godot4"):
        found = shutil.which(name)
        if found:
            return found
    for candidate in (
        pathlib.Path(r"J:\dev\godot\tools\Godot_v4.6.3-stable_win64_console.exe"),
        pathlib.Path(r"J:\dev\godot\tools\Godot_v4.3-stable_win64_console.exe"),
    ):
        if candidate.exists():
            return str(candidate)
    return None


def cmd_init(args: argparse.Namespace) -> int:
    pack_id: str = args.pack_id
    if not ID_RE.match(pack_id):
        print(f"ERROR: Invalid pack_id '{pack_id}'. Must match {ID_RE.pattern}", file=sys.stderr)
        return 1
    out_root = pathlib.Path(args.out).resolve()
    pack_dir = out_root / pack_id
    if pack_dir.exists() and not args.force:
        print(f"ERROR: Directory already exists: {pack_dir} (use --force to overwrite)", file=sys.stderr)
        return 1

    (pack_dir / "data" / "fleet").mkdir(parents=True, exist_ok=True)
    (pack_dir / "data" / "events").mkdir(parents=True, exist_ok=True)

    try:
        rel_schema = os.path.relpath(SCHEMAS_DIR / "mod.schema.json", pack_dir).replace("\\", "/")
    except ValueError:
        rel_schema = (SCHEMAS_DIR / "mod.schema.json").resolve().as_uri()
    manifest = {
        "$schema": rel_schema,
        "id": pack_id,
        "name": args.name or pack_id,
        "version": "0.1.0",
        "author": args.author or "Modder",
        "description": args.description or "Starrail Legacy expansion pack.",
        "game_version": ">=0.1.11",
        "dependencies": [],
        "optional_dependencies": [],
        "load_after": [],
        "load_before": [],
    }
    (pack_dir / "mod.json").write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    (pack_dir / "README.md").write_text(
        f"# {manifest['name']} (`{pack_id}`)\n\n"
        f"Validate locally:\n\n```powershell\npython tools/mod_cli.py validate {pack_dir}\n```\n",
        encoding="utf-8",
    )
    print(f"Created mod scaffold at {pack_dir}")
    return 0


def _validate_json_schemas(pack_dir: pathlib.Path) -> tuple[list[str], bool]:
    errors: list[str] = []
    manifest_path = pack_dir / "mod.json"
    if not manifest_path.exists():
        return [f"Missing mod.json in {pack_dir}"], False

    files_to_check: list[tuple[pathlib.Path, pathlib.Path | None]] = [
        (manifest_path, SCHEMAS_DIR / "mod.schema.json"),
    ]
    for rel, schema_path in DOMAIN_SCHEMA_MAP.items():
        candidate = pack_dir / rel
        if candidate.exists():
            files_to_check.append((candidate, schema_path))

    events_dir = pack_dir / "data" / "events"
    if events_dir.is_dir():
        for ev_file in sorted(events_dir.glob("*.json")):
            if ev_file.name == "responses.json":
                continue
            files_to_check.append((ev_file, SCHEMAS_DIR / "domains" / "events_authored.schema.json"))

    jsonschema_mod = None
    try:
        import jsonschema  # type: ignore
        jsonschema_mod = jsonschema
    except ImportError:
        jsonschema_mod = None

    for file_path, schema_path in files_to_check:
        try:
            data = json.loads(file_path.read_text(encoding="utf-8"))
        except Exception as exc:
            errors.append(f"{file_path.relative_to(pack_dir)}: JSON parse error: {exc}")
            continue

        if jsonschema_mod is not None and schema_path is not None and schema_path.exists():
            try:
                schema = json.loads(schema_path.read_text(encoding="utf-8"))
                base_uri = schema_path.resolve().as_uri()
                try:
                    import referencing  # type: ignore
                    import referencing.jsonschema  # type: ignore

                    def _retrieve(uri: str) -> referencing.Resource:
                        if uri.startswith("https://starrail-legacy.local/schemas/"):
                            rel = uri.removeprefix("https://starrail-legacy.local/schemas/")
                            local = SCHEMAS_DIR / rel
                            return referencing.Resource.from_contents(json.loads(local.read_text(encoding="utf-8")))
                        raise referencing.exceptions.NoSuchResource(uri)

                    registry = referencing.Registry(retrieve=_retrieve)
                    validator_cls = jsonschema_mod.validators.validator_for(schema)
                    validator = validator_cls(schema, registry=registry)
                    validator.validate(data)
                except ImportError:
                    import warnings
                    with warnings.catch_warnings():
                        warnings.simplefilter("ignore", DeprecationWarning)
                        resolver_cls = getattr(jsonschema_mod, "RefResolver", None)
                        if resolver_cls is not None:
                            resolver = resolver_cls(base_uri=base_uri, referrer=schema)
                            jsonschema_mod.validate(instance=data, schema=schema, resolver=resolver)
                        else:
                            jsonschema_mod.validate(instance=data, schema=schema)
            except Exception as exc:
                errors.append(f"{file_path.relative_to(pack_dir)}: Schema validation failed: {exc}")

    return errors, (jsonschema_mod is not None)


def cmd_validate(args: argparse.Namespace) -> int:
    pack_dir = pathlib.Path(args.pack_dir).resolve()
    if not pack_dir.is_dir():
        print(f"ERROR: Pack directory not found: {pack_dir}", file=sys.stderr)
        return 1

    schema_errors, used_jsonschema = _validate_json_schemas(pack_dir)
    if schema_errors:
        for err in schema_errors:
            print(f"ERROR: {err}", file=sys.stderr)
        return 1

    if not used_jsonschema:
        print("INFO: Python 'jsonschema' package not installed; ran JSON syntax check only.")

    if args.schema_only:
        print(f"OK (schema-only): {pack_dir}")
        return 0

    manifest = json.loads((pack_dir / "mod.json").read_text(encoding="utf-8"))
    pack_id = manifest.get("id", pack_dir.name)
    godot_bin = find_godot_bin(args.godot)
    if not godot_bin:
        print("ERROR: Godot executable not found. Pass --godot <path> or set GODOT_BIN, or use --schema-only.", file=sys.stderr)
        return 1

    mods_root = pack_dir.parent
    cmd = [
        godot_bin,
        "--headless",
        "--path",
        str(REPO_ROOT),
        "--script",
        "res://tools/validate_mod.gd",
        "--",
        str(mods_root),
        "--pack",
        str(pack_id),
    ]
    if args.json:
        cmd.append("--json")
    proc = subprocess.run(cmd, cwd=str(REPO_ROOT))
    return proc.returncode


def cmd_pack(args: argparse.Namespace) -> int:
    pack_dir = pathlib.Path(args.pack_dir).resolve()
    manifest_path = pack_dir / "mod.json"
    if not manifest_path.exists():
        print(f"ERROR: Missing mod.json in {pack_dir}", file=sys.stderr)
        return 1
    manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    pack_id = manifest["id"]
    version = manifest["version"]
    out_zip = pathlib.Path(args.out).resolve() if args.out else (REPO_ROOT / "dist" / f"{pack_id}-{version}.zip")
    out_zip.parent.mkdir(parents=True, exist_ok=True)

    with zipfile.ZipFile(out_zip, "w", compression=zipfile.ZIP_DEFLATED) as zf:
        for file_path in sorted(pack_dir.rglob("*")):
            if file_path.is_file():
                arcname = f"{pack_id}/{file_path.relative_to(pack_dir).as_posix()}"
                zf.write(file_path, arcname)
    print(f"Packed {out_zip}")
    return 0


def cmd_install(args: argparse.Namespace) -> int:
    pack_dir = pathlib.Path(args.pack_dir).resolve()
    manifest_path = pack_dir / "mod.json"
    if not manifest_path.exists():
        print(f"ERROR: Missing mod.json in {pack_dir}", file=sys.stderr)
        return 1
    manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    pack_id = manifest["id"]
    mods_root = pathlib.Path(args.mods_root).resolve() if args.mods_root else default_user_mods_dir()
    dest = mods_root / pack_id
    if dest.exists():
        shutil.rmtree(dest)
    mods_root.mkdir(parents=True, exist_ok=True)
    shutil.copytree(pack_dir, dest)
    print(f"Installed '{pack_id}' to {dest}")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description="Starrail Legacy Mod Developer CLI")
    sub = parser.add_subparsers(dest="command", required=True)

    p_init = sub.add_parser("init", help="Create a new mod scaffold")
    p_init.add_argument("pack_id", help="Unique mod id (ASCII)")
    p_init.add_argument("--name", default="", help="Display name")
    p_init.add_argument("--author", default="", help="Author name")
    p_init.add_argument("--description", default="", help="Short description")
    p_init.add_argument("--out", default=".", help="Parent directory for the new mod folder")
    p_init.add_argument("--force", action="store_true", help="Overwrite existing directory")
    p_init.set_defaults(func=cmd_init)

    p_val = sub.add_parser("validate", help="Validate a mod pack")
    p_val.add_argument("pack_dir", help="Path to mod folder containing mod.json")
    p_val.add_argument("--schema-only", action="store_true", help="Skip Godot headless semantic validation")
    p_val.add_argument("--godot", default=None, help="Path to Godot console executable")
    p_val.add_argument("--json", action="store_true", help="Emit JSON output from Godot validator")
    p_val.set_defaults(func=cmd_validate)

    p_pack = sub.add_parser("pack", help="Package a mod folder into a distributable .zip")
    p_pack.add_argument("pack_dir", help="Path to mod folder")
    p_pack.add_argument("--out", default="", help="Output .zip path")
    p_pack.set_defaults(func=cmd_pack)

    p_inst = sub.add_parser("install", help="Install a mod folder into user://mods")
    p_inst.add_argument("pack_dir", help="Path to mod folder")
    p_inst.add_argument("--mods-root", default="", help="Override target mods directory")
    p_inst.set_defaults(func=cmd_install)

    args = parser.parse_args()
    return args.func(args)


if __name__ == "__main__":
    raise SystemExit(main())
