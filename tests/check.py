"""Offline source checks. Run from the repository with Python 3.9+."""
import argparse
import codecs
import re
from pathlib import Path
from xml.etree import ElementTree

ROOT = Path(__file__).resolve().parents[1]
FILES = [
    ".gitattributes", ".gitignore", "README.md", "Start.bat", "LICENSE",
    "CHANGELOG.md", ".github/ISSUE_TEMPLATE/bug_report.md",
    "app/Catalog.ps1", "app/Cleanup.ps1", "app/Core.ps1", "app/Mover.ps1", "app/Apps.ps1",
    "app/Presets.ps1", "app/Repair.ps1", "app/System.ps1", "app/Settings.ps1", "app/Lang.ps1", "app/Tweaker.ps1", "app/UI.xaml",
    "app/lang/de.ps1", "app/lang/en.ps1", "app/lang/es.ps1", "app/lang/kk.ps1", "app/lang/pt-BR.ps1", "app/lang/ru.ps1", "app/lang/tr.ps1", "app/lang/zh-CN.ps1",
    "app/Changes.ps1", "app/Health.ps1", "app/Metrics.ps1", "app/Profiles.ps1", "app/History.ps1", "app/Options.ps1",
    "app/Support.ps1", "config/donate.example.json", "config/supporters.example.json", "config/apps.json", "app/Refresh.ps1", "app/ToolsUI.ps1", "config/app.json", "docs/Myths.md",
    "config/ooshutup10-claude.cfg", "tests/Check.ps1",
    "app/Version.ps1", "tools/Build-Release.ps1", "docs/Windows10.md",
    "SECURITY.md", "CONTRIBUTING.md", "CODE_OF_CONDUCT.md",
    ".github/ISSUE_TEMPLATE/feature_request.md", ".github/ISSUE_TEMPLATE/tweak_request.md",
    ".github/PULL_REQUEST_TEMPLATE.md",
]
parser = argparse.ArgumentParser()
parser.add_argument("--normalize", action="store_true", help="Fix only BOM and line endings in listed project files")
args = parser.parse_args()


def check(condition, message):
    if not condition:
        raise SystemExit("FAIL " + message)


def read(relative):
    path = ROOT / relative
    check(path.resolve() == path and path.is_file(), "missing or linked file " + relative)
    raw = path.read_bytes()
    text = raw.decode("utf-8-sig")
    bom = codecs.BOM_UTF8 if path.suffix == ".ps1" else b""
    canonical = bom + text.replace("\r\n", "\n").replace("\n", "\r\n").encode()
    if args.normalize and raw != canonical:
        path.write_bytes(canonical)
        raw = path.read_bytes()
        print("Normalized", relative)
    check(raw == canonical and not text.startswith("\ufeff") and "\ufffd" not in text, "encoding " + relative)
    return text.replace("\r\n", "\n")


def check_delimiters(name, text):
    # PowerShell parser in Check.ps1 is authoritative. This quick check also runs off Windows.
    stack = []
    start = None
    for number, line in enumerate(text.splitlines(), 1):
        if start:
            if line.startswith("#>" if start == "#" else start + "@"):
                start = None
            continue
        if re.search(r"""@['"]\s*$""", line):
            start = line.rstrip()[-1]
            continue
        if line.startswith("<#"):
            start = "#"
            continue
        clean = re.sub(r"""'(?:''|[^'])*'|"(?:\x60.|[^"\x60])*"|#.*$""", "", line)
        check(not re.search(r"\?\?|\?\.|\?\[|&&|\|\||\s\?\s|ForEach-Object\s+-Parallel", clean, re.I),
              f"unsupported syntax {name}:{number}")
        for symbol in clean:
            if symbol in "{[(":
                stack.append(symbol)
            elif symbol in "}])":
                check(stack and stack.pop() == {"}": "{", "]": "[", ")": "("}[symbol],
                      f"unbalanced delimiter {name}:{number}")
    check(not stack and not start, "unclosed delimiter or here-string " + name)


data = {f: read(f) for f in FILES}
print(f"PASS UTF-8, PS1 BOM, CRLF ({len(data)} files)")
sources = {k: v for k, v in data.items() if k.endswith(".ps1")}
for name, text in sources.items():
    check_delimiters(name, text)
    for func in re.findall(r"^function\s+([\w-]+)", text, re.M | re.I):
        check(re.fullmatch(r"[A-Za-z]+-Tw\w+", func), "unexpected function name " + func)
print("PASS delimiters, here-strings, PowerShell 5.1 syntax screen, function names")

application = "\n".join(v for k, v in data.items() if k.startswith(("app/", "config/")))
non_repair = "\n".join(v for k, v in data.items() if k.startswith(("app/", "config/")) and k != "app/Repair.ps1")
check(not re.search(r"(?i)(?<![a-z])(?:[de]:[\\/]|c:[\\/]users[\\/])|RTX 4050|ASUS TUF|GameModeX|Mem Reduct", application),
      "machine-specific reference")
release_call = 'Invoke-RestMethod -Uri $uri -Method Get -UseBasicParsing -MaximumRedirection 0 -TimeoutSec 10'
check(sources["app/Options.ps1"].count(release_call) == 1 and
      application.count('https://api.github.com/repos/$repo/releases/latest') == 1, "release check")
check(not re.search(r"(?i)\b(Invoke-WebRequest|Invoke-RestMethod|DownloadFile|DownloadString|Invoke-Expression)\b",
                    application.replace(release_call, "", 1)),
      "network or external script invocation")
non_apps_code = "\n".join(v for k, v in sources.items() if k.startswith("app/") and k != "app/Apps.ps1" and not k.startswith("app/lang/"))
check(not re.search(r"(?i)\bwinget(?:\.exe)?\s+(?:install|upgrade|uninstall|source|search|show|list)\b", non_apps_code),
      "winget CLI invocation outside app/Apps.ps1")
check(not re.search(r"(?i)Disable\w+\s+\$true|MAPSReporting\s+Disabled|sec\.uacoff|Remove-AppxProvisionedPackage|Set-Service[^\n]*(wuauserv|bits)[^\n]*Disabled", application),
      "unsafe action")
check(not re.search(r"(?i)Stop-Service\s+(?:-Name\s+)?['" + '"' + r"]?(wuauserv|bits)", non_repair),
      "unsafe service stop outside repair")
check(re.search(r"finally\s*\{[^}]*Start-Service\s+-Name\s+\$svc", sources["app/Repair.ps1"], re.S),
      "Repair.ps1 must restart update services in finally")
profile = data["config/ooshutup10-claude.cfg"]
check(not re.search(r"^(?:S01[234]|W\d{3}|E[12]?06|E[12]2[67])\s", profile, re.M), "sensitive O&O setting")
print("PASS path, network, protected actions and O&O screens")

lang = sources["app/Lang.ps1"]
locales = re.findall(r"Code = '([^']+)'", lang)
check(locales and "en" in locales and len(locales) == len(set(locales)), "TwLanguages list")
translations = {}
for locale in locales:
    rel = f"app/lang/{locale}.ps1"
    check(rel in sources, "missing lang file in FILES " + rel)
    items = re.findall(r"^    '([^']+)' = '(.+)'$", sources[rel], re.M)
    translations[locale] = dict(items)
    check(items and len(items) == len(translations[locale]), "duplicate or empty translation " + locale)
en = translations["en"]
used = set(re.findall(r"Get-TwText '([^']+)'", application))
for locale, tbl in translations.items():
    check(tbl.keys() == en.keys(), f"translations key mismatch {locale}: extra={tbl.keys()-en.keys()} missing={en.keys()-tbl.keys()}")
check(used <= en.keys(), "translations missing used " + str(used - en.keys()))
for key in en:
    en_slots = sorted(re.findall(r"\{\d[^}]*\}", en[key]))
    for locale, tbl in translations.items():
        check(sorted(re.findall(r"\{\d[^}]*\}", tbl[key])) == en_slots, f"placeholder mismatch {locale} {key}")
# Lookup through metadata, table headers and menus is as necessary as direct Get-TwText calls.
code = "\n".join(v for k, v in sources.items() if k.startswith("app/") and k != "app/Lang.ps1" and not k.startswith("app/lang/"))
indirect = set(re.findall(r"'([a-zA-Z0-9_.-]+)'", code)) & en.keys()
for prefix, suffixes in {
    "metrics.": "BootMs Processes RamBytes RunningServices Startup TempBytes",
    "plan.": "Explorer Logoff None Reboot",
    "repair.group.": "network reports storage system",
    "sw.group.": "browsers messengers games media office utilities dev",
}.items():
    check(f"Get-TwText ('{prefix}' +" in code, "missing dynamic lookup " + prefix)
    indirect.update(prefix + item for item in suffixes.split())
import json as _json
apps_catalog = _json.loads(data["config/apps.json"])
check(isinstance(apps_catalog, list) and len(apps_catalog) >= 35, "config/apps.json count")
for _app in apps_catalog:
    indirect.add("sw." + _app["key"] + ".what")
check(en.keys() == used | indirect, "unreferenced or missing keys " + str(en.keys() ^ (used | indirect)))
print(f"PASS {'/'.join(l.upper() for l in locales)} ({len(en)} keys per language, {len(used)} direct, {len(indirect - used)} indirect)")

xml = ElementTree.fromstring(data["app/UI.xaml"])
attr = "{http://schemas.microsoft.com/winfx/2006/xaml}Name"
controls = {e.attrib[attr] for e in xml.iter() if attr in e.attrib}
refs = set(re.findall(r"\$ui\.(\w+)", sources["app/Tweaker.ps1"] + sources["app/ToolsUI.ps1"]))
check(refs <= controls, "missing XAML controls " + str(refs - controls))
print(f"PASS XML and named controls ({len(refs)} referenced)")

for name in ("Catalog", "Cleanup", "Mover", "Repair"):
    ids = re.findall(r"@\{ Id = '([^']+)'", sources[f"app/{name}.ps1"])
    check(ids and len(ids) == len(set(ids)), "IDs in " + name)
    print(f"PASS {name} ({len(ids)} unique IDs)")
matrix = re.findall(r"^\| \x60([\w.]+)\x60 \|", data["docs/Windows10.md"], re.M)
catalog = re.findall(r"@\{ Id = '([^']+)'", sources["app/Catalog.ps1"])
check(sorted(matrix) == sorted(catalog), "Windows 10 catalog matrix")
check((ROOT / "docs/screenshot.png").read_bytes().startswith(b"\x89PNG\r\n\x1a\n")
      and "](docs/screenshot.png)" in data["README.md"], "README screenshot")
print("PASS Windows 10 matrix and screenshot")
# The GUI only sees the worker's projection. Every catalog field it filters or shows must travel.
display = re.search(r"\$display = foreach \(\$item in \$script:TwCatalog\) \{(.*?)\r?\n\}", sources["app/Tweaker.ps1"], re.S)
check(display and all(f"{k} = $item.{k}" in display.group(1) for k in ("Level", "What", "Affects")),
      "Worker display catalog fields")
print("PASS worker display catalog carries Level, What and Affects")
ignored = set(data[".gitignore"].splitlines())
check({"backups/", "logs/", "history/", "*.w11t.json", "config/moves.json", "config/settings.json", "*.log", "*.tw-bak",
       "Thumbs.db", "desktop.ini", "/dist/", "/config/donate.json", "/config/supporters.json"} <= ignored, "missing exclusions")
for pattern in ("*.ps1", "*.psm1", "*.bat", "*.cmd", "*.xaml", "*.md", "*.cfg", "*.json"):
    check(pattern + " text eol=crlf" in data[".gitattributes"], "missing eol for " + pattern)
print("PASS Git exclusions and attributes")
for f in ("config/moves.json", "config/settings.json", "backups", "logs"):
    if (ROOT / f).exists():
        print("LOCAL ONLY", f)
