#!/usr/bin/env python3
"""Emit only fixed, non-sensitive diagnostic categories for the synthetic CI lab."""
from pathlib import Path
import re
import sys
import xml.etree.ElementTree as ET

log = Path(sys.argv[1]).read_text(errors="replace") if Path(sys.argv[1]).exists() else ""
checks = [
    (r"Refusing to run: expected exactly", "Preflight: número inesperado de dispositivos ADB; execução recusada"),
    (r"Refusing target:", "Preflight: alvo não corresponde a emulador Android 12; execução recusada"),
    (r"adb not found|Set ANDROID_SERIAL", "Preflight: ADB ou serial de emulador ausente"),
    (r"Could not resolve|Could not download|Could not GET|Connection timed out", "Dependências: download ou resolução falhou"),
    (r"SDK location not found|Failed to install the following Android SDK packages", "Configuração: SDK Android indisponível"),
    (r":app:compile\w*(?:Java|Kotlin)\w* FAILED|error: (?:cannot find symbol|package .* does not exist|incompatible types)", "Compilação Java/Kotlin falhou"),
    (r"Android resource linking failed|:app:process\w*Resources FAILED", "Compilação de recursos Android falhou"),
    (r"No connected devices|No devices found", "Instrumentação: nenhum emulador conectado"),
    (r"INSTALL_FAILED|Failed to install", "Instrumentação: instalação do aplicativo sintético falhou"),
]
found = False
for pattern, message in checks:
    if re.search(pattern, log, re.IGNORECASE | re.DOTALL):
        print("::error title=Hands12 lab::" + message)
        found = True

assertions = [
    ("OWN_CONTENT_ONLY display creation failed", "Sistema não criou display virtual solicitado"),
    ("Refusing default/invalid display id", "Display inválido ou principal foi recusado"),
    ("Created display vanished", "Display criado não estava mais disponível"),
    ("Framework denied this activity", "Android recusou abrir atividade sintética no display"),
    ("Probe activity did not report creation", "Atividade sintética não confirmou criação no prazo"),
    ("Activity landed on a different display", "Atividade abriu em display diferente do solicitado"),
    ("Probe activity did not draw", "Atividade não confirmou desenho no display solicitado"),
    ("ImageReader received no post-draw frame", "Superfície não entregou frame com a cor sintética esperada"),
    ("IllegalStateException", "Teste encontrou IllegalStateException"),
    ("SecurityException", "Teste encontrou SecurityException"),
]
for p in Path("app/build/outputs/androidTest-results").rglob("*.xml"):
    try:
        tree = ET.parse(p)
    except (ET.ParseError, OSError):
        continue
    for failure in tree.findall(".//failure") + tree.findall(".//error"):
        text = (failure.get("message") or "") + " " + (failure.text or "")
        matched = False
        diagnostic = re.search(r'DIAG_ONLY private=(true|false) secondary=(true|false) same_uid=(true|false) embedding_permission=(true|false) internal_permission=(true|false) allowed=(true|false)', text)
        if diagnostic:
            names = ['display_private', 'secondary_supported', 'uid_matches', 'embedding_permission', 'internal_permission', 'launch_allowed']
            print('::error title=Hands12 policy diagnostic::' + ' '.join(f'{key}={value}' for key, value in zip(names, diagnostic.groups())))
            found = matched = True
            continue
        for needle, message in assertions:
            if needle in text:
                print("::error title=Hands12 lab::" + message)
                found = matched = True
                break
        if not matched:
            print("::error title=Hands12 lab::Teste instrumentado falhou por motivo não classificado")
            found = True
if not found:
    print("::error title=Hands12 lab::Falha não classificada; logs privados precisam de inspeção")
