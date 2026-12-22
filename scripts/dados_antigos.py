#!/usr/bin/env python3
"""Um evento grande como a versão 0.10.2 gravava, com dados inventados, para
testar no Mac a passagem para o formato novo (scripts/atualizacao.sh).

  dados_antigos.py criar <pasta de dados do app> <pasta das fotos> [fotos]
  dados_antigos.py conferir <pasta de dados do app> <pasta das fotos>

"criar" não toca em nada se já houver dados do app na pasta. "conferir" compara
o que o app deixou com o que havia: fotos, decisões, revisões, exemplos e XMP.
"""
import hashlib
import json
import random
import sys
from datetime import datetime, timedelta, timezone
from pathlib import Path

EVENT = "B4A33E31-0CBD-4CA3-A7D7-32FE61EA196F"
PROFILE = "A5FB83DA-AD08-434C-A3CA-DD592AD39BE6"
START = datetime(2026, 12, 13, 19, 0, tzinfo=timezone.utc)
CAMERAS = [("Canon EOS 6D", "6D-1"), ("Canon EOS 5D Mark III", "5D-1")]
LENSES = ["EF35mm f/1.4L USM", "EF135mm f/2L USM", "50mm F1.4 DG HSM | Art 014"]
LOOKS = [
    ("A0", "Palco Quente", {"Contrast2012": "+25", "Shadows2012": "+30", "Vibrance": "+18"}),
    ("A1", "PB", {"Contrast2012": "+45", "ConvertToGrayscale": "True"}),
]
XMP = """<x:xmpmeta xmlns:x="adobe:ns:meta/" x:xmptk="PhotoEditor XMP">
 <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
  <rdf:Description
     rdf:about=""
     xmlns:crs="http://ns.adobe.com/camera-raw-settings/1.0/"
     xmlns:xmp="http://ns.adobe.com/xap/1.0/"
     xmp:CreatorTool="PhotoEditor 0.10.2"
     xmp:MetadataDate="2026-12-13T22:00:00Z"
     xmp:Rating="{rating}"
{settings}/>
 </rdf:RDF>
</x:xmpmeta>
"""


def when(seconds):
    return (START + timedelta(seconds=seconds)).strftime("%Y-%m-%dT%H:%M:%SZ")


def content_hash(data):
    """A mesma conta do app (FNV-1a de 64 bits)."""
    value = 0xCBF29CE484222325
    for byte in data:
        value = ((value ^ byte) * 0x100000001B3) & 0xFFFFFFFFFFFFFFFF
    return f"{value:016x}"


def analysis(number, chance):
    scene = number // 5
    camera, serial = CAMERAS[0 if number % 4 == 0 else 1]
    sharp = 6.0 if number % 13 == 4 else chance.uniform(200, 900)
    light = 0.9 if number % 29 == 7 else chance.uniform(0.15, 0.4)
    center = random.Random(scene)
    result = {
        "captureDate": when(scene * 40 + (number % 5)),
        "cameraModel": camera, "cameraSerial": serial, "lensModel": LENSES[scene % 3],
        "iso": [1600, 3200, 6400][scene % 3], "shutterSeconds": 0.005, "aperture": 2, "focalLength": 50,
        "pixelWidth": 5760, "pixelHeight": 3840, "orientation": 8 if number % 4 == 1 else 1,
        "asShotTemperature": round(chance.uniform(3600, 5200), 3), "asShotTint": round(chance.uniform(-6, 12), 3),
        "sharpness": sharp, "meteringVersion": 2, "handsRaised": 0, "peopleCount": 1 + number % 4,
        "featurePrint": [round(center.uniform(-1, 1) + chance.uniform(-0.05, 0.05), 6) for _ in range(768)],
        "subject": {
            "source": "faces" if number % 3 else "person", "bounds": {"x": 0.3, "y": 0.15, "width": 0.4, "height": 0.7},
            "coverage": 0.2, "meanLuma": light + 0.1, "p95Luma": 0.7, "highlightClip": 0.01, "backgroundLuma": light * 0.4,
            "backgroundShadowClip": 0.4, "sharpness": sharp * 0.5, "backgroundSharpness": sharp * 0.3,
        },
        "color": {
            "saturation": 0.3, "colorfulness": 0.3, "strongColorFraction": 0.1, "dominantHue": round(chance.uniform(0, 360), 2),
            "dominantShare": 0.6, "castStrength": 0.1, "skinHue": 24, "skinSaturation": 0.35,
        },
        "sceneLabels": [{"identifier": "concert", "confidence": 0.7}, {"identifier": "people", "confidence": 0.9}],
        "tone": {"p5": 0.02, "p50": 0.2, "p95": 0.7, "localContrast": 0.05, "haze": 0.1, "brightLights": 0.01, "coloredLights": 0.02},
    }
    if number % 3:
        result["subject"]["faceLuma"] = min(0.9, light + 0.2)
    return result, light, sharp


def photo(number, chance):
    name = f"IMG_{number + 1:04d}.CR2"
    data, light, sharp = analysis(number, chance)
    data.update({
        "id": name, "aestheticScore": round(chance.uniform(-0.3, 0.7), 4),
        "exposure": {"meanLuma": light, "highlightClip": 0.4 if light > 0.8 else 0.01, "shadowClip": 0.1},
        "faces": [],
    })
    if number % 3:
        eye = 0.05 if number % 17 == 3 else 0.3
        box = {"y": 0.3, "width": 0.03, "height": 0.02}
        data["faces"] = [{
            "bounds": {"x": 0.4, "y": 0.25, "width": 0.16, "height": 0.22}, "captureQuality": round(chance.uniform(0.4, 0.9), 4),
            "leftEyeOpenness": eye, "rightEyeOpenness": eye, "leftEyeBounds": {"x": 0.43, **box}, "rightEyeBounds": {"x": 0.49, **box},
            "sharpness": sharp * 0.6, "eyeFocus": 0.3 if sharp < 50 else 0.7, "faceFocus": 0.7, "luma": min(0.9, light + 0.2),
            "smile": 0.5, "mouthOpenness": 0.05, "mouthAsymmetry": 0.03, "yaw": 4, "pitch": 2, "roll": 1,
        }]

    blurry = sharp < 50
    automatic = "reject" if blurry else "keep"
    chosen = {"keep": "reject", "reject": "keep"}[automatic] if number % 9 == 2 else automatic
    is_highlight = not blurry and number % 10 == 9
    preset, _, look = LOOKS[1 if number % 6 == 5 else 0]
    values = {
        "ProcessVersion": "15.4", "WhiteBalance": "Custom", "Temperature": str(4200 + number % 7 * 50), "Tint": "+4",
        "Exposure2012": f"{0.8 - light * 2:+.2f}", "AlreadyApplied": "False", "HasSettings": "True", "PerspectiveUpright": "0", **look,
    }
    rating = -1 if chosen == "reject" else 3 if is_highlight else 2
    text = XMP.format(rating=rating, settings="\n".join(f'     crs:{key}="{value}"' for key, value in values.items())).encode()
    digest = content_hash(text)

    def plain(value):
        try:
            return f"{float(value):g}"
        except ValueError:
            return value.lower()

    develop = {key: "15.4" if key == "ProcessVersion" else plain(value) for key, value in values.items() if key not in ("AlreadyApplied", "HasSettings")}
    result = {
        "id": name, "analysis": data, "override": chosen, "writtenSidecarHash": digest,
        "written": {"rating": rating, "develop": develop, "keywords": [], "hash": digest},
        "decision": {
            "verdict": automatic, "rejectReasons": ["blurry"] if blurry else [], "flags": [], "score": 0.4 if blurry else 0.66,
            "isHighlight": is_highlight, "isSequencePick": False, "focus": 0.3 if blurry else 0.7, "focusThreshold": 0.49,
        },
        "plan": {
            "presetID": preset, "method": "neighbors", "source": "examples", "confidence": 1, "scene": ["portrait", "stage"],
            "referenceFiles": ["EX_0001.CR2"], "notes": ["exposureFromSubject"], "monochromeLikelihood": 0,
            "settings": {"elements": [], "values": values},
        },
    }
    return result, text


def example(number, chance):
    data, light, _ = analysis(number, chance)
    preset, _, look = LOOKS[number // 5 % 2]
    data.update({
        "id": f"ex-{number}", "fileName": f"EX_{number:04d}.CR2", "capturedAt": data.pop("captureDate"), "addedAt": when(-86400),
        "meanLuma": light, "highlightClip": 0.01, "shadowClip": 0.1, "presetID": preset, "source": f"Culto {number // 40}",
        "settings": {"elements": [], "values": {
            "ProcessVersion": "15.4", "HasSettings": "True", "Temperature": str(4200 + number % 7 * 50), "Tint": "+6",
            "Exposure2012": f"{0.8 - light * 2:+.2f}", **look,
        }},
    })
    return data


def create(support, folder, count):
    found = sorted(item.name for item in support.iterdir()) if support.exists() else []
    if found:
        print("Já estava na pasta de dados:", ", ".join(found))
    if {"Profiles", "Sessions", "import-ledger.json"} & set(found):
        sys.exit(f"{support} já tem dados: nada foi criado")
    chance = random.Random(42)
    folder.mkdir(parents=True)
    photos, feedback, sums, entries = [], [], {}, {}
    for number in range(count):
        item, text = photo(number, chance)
        photos.append(item)
        (folder / item["id"]).write_bytes(b"raw %d" % number)
        (folder / item["id"]).with_suffix(".xmp").write_bytes(text)
        sums[item["id"]] = hashlib.sha256(text).hexdigest()
        feedback.append({
            "sessionID": EVENT, "photoID": item["id"], "camera": item["analysis"]["cameraModel"], "automatic": item["decision"]["verdict"],
            "chosen": item["override"], "reasons": item["decision"]["rejectReasons"], "focus": item["decision"]["focus"], "focusThreshold": 0.49,
            "date": when(90000 + number * 1.5),
        })
        entries[f"{item['id']}|24000000|1796950000"] = {"folderPath": str(folder), "eventName": "Festa", "importedAt": when(0)}
    profile = {
        "id": PROFILE, "name": "Cultos", "symbol": "camera.aperture", "eventNamePrefix": "", "createdAt": when(-90 * 86400), "updatedAt": when(0),
        "culling": {"enabled": True, "useLearning": True}, "editing": {"enabled": True, "defaultPresetID": "A0", "learnFromExamples": True},
        "importing": {"fileTypes": "rawOnly", "resolveNameCollisionsWithCamera": True}, "styleBook": {"assignments": {}, "styles": []},
        "output": {
            "highlightFraction": 0.1, "highlightRating": 3, "keptRating": 2, "ratingsVersion": 3, "rejectMarking": "rejectRating", "writeKeywords": True,
        },
    }
    event = {
        "id": EVENT, "eventName": "Festa", "folderPath": str(folder), "profileID": PROFILE, "createdAt": when(0), "eventDate": when(0),
        "status": "ready", "sidecarsUpdatedAt": when(100000), "photos": photos,
        "timings": {
            "startedAt": when(0), "finishedAt": when(900), "copySeconds": 300, "analysisSeconds": 600, "decisionSeconds": 0, "writeSeconds": 0,
            "copiedFiles": count, "copiedBytes": 1000, "analyzedPhotos": count, "parts": 1,
        },
    }
    home = support / "Profiles" / PROFILE
    (home / "Presets").mkdir(parents=True)
    (support / "Sessions").mkdir()
    for identifier, name, look in LOOKS:
        attributes = " ".join(f'crs:{key}="{value}"' for key, value in look.items())
        (home / "Presets" / f"{name}.xmp").write_text(
            '<x:xmpmeta xmlns:x="adobe:ns:meta/"><rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">\n'
            f'<rdf:Description rdf:about="" xmlns:crs="http://ns.adobe.com/camera-raw-settings/1.0/" crs:PresetType="Normal" crs:UUID="{identifier}" '
            f'crs:ProcessVersion="15.4" {attributes} crs:HasSettings="True">\n<crs:Name><rdf:Alt><rdf:li xml:lang="x-default">{name}</rdf:li></rdf:Alt></crs:Name>'
            "</rdf:Description></rdf:RDF></x:xmpmeta>", encoding="utf-8")
    write = lambda path, value: path.write_text(json.dumps(value, ensure_ascii=False, separators=(",", ":")), encoding="utf-8")
    write(home / "profile.json", profile)
    write(home / "cull-feedback.json", feedback)
    write(home / "examples.json", [example(number, chance) for number in range(120)])
    write(support / "import-ledger.json", {"entries": entries})
    write(support / "Sessions" / f"{EVENT}.json", event)
    write(folder / "esperado.json", {"xmp": sums, "decisoes": {item["id"]: item["override"] for item in photos}, "exemplos": 120})
    kept = sum(item["override"] == "keep" for item in photos)
    size = (support / "Sessions" / f"{EVENT}.json").stat().st_size
    print(f"Dados da 0.10.2: {count} fotos ({size // 1_000_000} MB), {kept} mantidas, {count - kept} rejeitadas")


def check(support, folder):
    expected = json.loads((folder / "esperado.json").read_text(encoding="utf-8"))
    decisions, problems = expected["decisoes"], []

    def equal(what, found, wanted):
        if found != wanted:
            problems.append(f"{what}: {found}, e deviam ser {wanted}")

    event = support / "Sessions" / EVENT
    if not (event / "event.json").exists():
        sys.exit("O evento não passou para o formato novo")
    summary = json.loads((event / "event.json").read_text(encoding="utf-8"))["summary"]
    equal("fotos", summary["photos"], len(decisions))
    equal("mantidas", summary["kept"], sum(value == "keep" for value in decisions.values()))
    equal("revisadas", summary["reviewed"], len(decisions))
    choices = json.loads((event / "choices.json").read_text(encoding="utf-8"))
    equal("decisões iguais às de antes", sum(choices.get(name, {}).get("v") == value for name, value in decisions.items()), len(decisions))
    equal("XMP que o app mudou sozinho", [name for name, digest in expected["xmp"].items()
                                          if hashlib.sha256((folder / name).with_suffix(".xmp").read_bytes()).hexdigest() != digest][:5], [])
    home = support / "Profiles" / PROFILE
    reviews = json.loads((home / "Reviews" / f"{EVENT}.json").read_text(encoding="utf-8"))
    equal("fotos nas suas revisões", len(reviews["photos"]), len(decisions))
    equal("exemplos", len(json.loads((home / "examples.json").read_text(encoding="utf-8"))), expected["exemplos"])
    equal("presets", len(list((home / "Presets").glob("*.xmp"))), len(LOOKS))
    equal("evento antigo ainda na pasta", (support / "Sessions" / f"{EVENT}.json").exists(), False)
    kept = list((support / "Backups").glob(f"*antes da*/Sessions/{EVENT}.json"))
    equal("cópias do evento antigo", len(kept), 1)
    if problems:
        sys.exit("\n".join(problems))
    print(f"Os dados da 0.10.2 chegaram inteiros: {summary['photos']} fotos, {summary['kept']} mantidas, {summary['rejected']} rejeitadas, todas revisadas")


if __name__ == "__main__":
    action, support, folder = sys.argv[1], Path(sys.argv[2]), Path(sys.argv[3])
    if action == "criar":
        create(support, folder, int(sys.argv[4]) if len(sys.argv) > 4 else 3000)
    else:
        check(support, folder)
