"""Os endereços da pilha de um relatório de falha do macOS (.ips), do mais fundo
para o começo: a da exceção, se houver, ou a da thread que caiu.

Uso: pilha.py <relatório.ips>
"""
import json
import re
import sys

with open(sys.argv[1], encoding="utf-8") as file:
    report = json.loads(file.read().split("\n", 1)[1])

frames = re.findall(r"0x[0-9a-f]{16}", "\n".join(report.get("asiBacktraces", [])))
if not frames:
    images = report["usedImages"]
    stack = report.get("lastExceptionBacktrace") or report["threads"][report.get("faultingThread", 0)]["frames"]
    frames = [hex(images[frame["imageIndex"]]["base"] + frame["imageOffset"]) for frame in stack]
print(" ".join(frames[:100]))
