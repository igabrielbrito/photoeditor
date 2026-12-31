#!/usr/bin/env python3
"""Resume uma amostra do `sample` do macOS: onde a janela gastou o tempo.

  amostra.py <arquivo.txt> [mais arquivos]

Mostra só a thread da janela, sem o tempo em que ela estava à toa: as funções
do app e do sistema que mais pesaram e o caminho até elas.
"""
import re
import sys
from collections import Counter
from pathlib import Path

LINE = re.compile(r"^ {4}([ +!:|]*)(\d+) (\S.*)$")
IDLE = {"mach_msg2_trap", "mach_msg_trap", "mach_msg_overwrite_trap", "__psynch_cvwait", "semaphore_wait_trap", "kevent_id"}


class Node:
    def __init__(self, count, text, parent):
        match = re.match(r"(.*?)  \(in ([^)]+)\)", text)
        self.name, self.library = match.groups() if match else (text.split("  [")[0], "")
        self.count, self.parent, self.children = count, parent, []

    @property
    def own(self):
        return self.count - sum(child.count for child in self.children)

    def walk(self):
        stack = [self]
        while stack:
            node = stack.pop()
            yield node
            stack.extend(reversed(node.children))


def main_thread(text):
    """A árvore de chamadas da thread da janela: a que roda o app. O nome dela
    muda quando ela atende mais de uma fila."""
    roots, path = [], []
    for line in text.splitlines():
        match = LINE.match(line)
        if not match:
            if roots and not line.strip():
                break
            continue
        depth, count, rest = len(match[1]) // 2, int(match[2]), match[3]
        node = Node(count, rest, None)
        if depth == 0 or not path:
            roots.append(node)
            path = [node]
            continue
        del path[depth:]
        node.parent = path[-1]
        path[-1].children.append(node)
        path.append(node)
    return next((root for root in roots if any("NSApplication run" in node.name for node in root.walk())), None)


def short(node, width=118):
    name = re.sub(r"\s+", " ", node.name)
    name = name if len(name) <= width else name[: width - 1] + "…"
    return f"{name}  ({node.library})"


def report(path):
    root = main_thread(Path(path).read_text(errors="replace"))
    print(f"\n=== {Path(path).stem}")
    if root is None:
        return print("sem a thread da janela:", " | ".join(line for line in Path(path).read_text(errors="replace").splitlines() if line.strip())[:600])
    idle = sum(node.own for node in root.walk() if node.name in IDLE)
    busy = root.count - idle
    print(f"ocupada em {busy} de {root.count} amostras ({busy * 100 // max(1, root.count)}%)")
    if busy < 20:
        return
    share = lambda count: f"{count * 100 / busy:5.1f}%"

    # Cada função uma vez por caminho, mesmo que chame a si mesma.
    total, own = Counter(), Counter()
    seen = {}
    for node in root.walk():
        above = seen.get(id(node.parent), frozenset())
        key = (short(node), node.library.startswith("PhotoEditor"))
        if key not in above:
            total[key] += node.count
        seen[id(node)] = above | {key}
        if node.own > 0 and node.name not in IDLE:
            own[short(node)] += node.own
    for title, items in [
        ("funções do app", [(name, count) for (name, is_app), count in total.most_common() if is_app and count <= busy]),
        ("funções do sistema", [(name, count) for (name, is_app), count in total.most_common() if not is_app and count < busy * 0.9]),
        ("onde parou", own.most_common()),
    ]:
        print(f"-- {title}")
        for name, count in items[:28]:
            if count >= busy * 0.015:
                print(f"{share(count)}  {name}")

    print("-- caminho")
    limit = busy * 0.04

    def tree(node, level):
        heavy = [child for child in node.children if child.count >= limit and child.name not in IDLE]
        is_split = len(heavy) > 1 or node.count - sum(child.count for child in heavy) >= limit
        is_app = node.library.startswith("PhotoEditor")
        if node.count <= busy and (is_split or is_app or not heavy):
            print(f"{share(node.count)}  {'  ' * min(level, 30)}{short(node, 100)}")
            level += 1
        for child in heavy:
            tree(child, level)

    sys.setrecursionlimit(20000)
    tree(root, 0)


for file in sys.argv[1:]:
    report(file)
