#!/usr/bin/env python3
"""把码表 tiger_table.txt（编码⇥字⇥词频，由 filter_table.py 筛好）和拆分表 tiger_roots.txt（字⇥字根⇥全码）
变成键盘和 App 直接读取的二进制索引 tiger_index.plist。运行时不再解析文本、不再建索引，只做一次 plist 读取。

用法：python3 build_index.py tiger_table.txt <输出 .plist> tiger_roots.txt official_roots.txt
（tiger_roots.txt 是拆分表，只给主 App 练字的"拆字理由"用；official_roots.txt 是官方字根图，给主 App 练字根用）
"""
import plistlib
import sys
from collections import defaultdict

src, dst, roots_file, chart_file = sys.argv[1:5]


def is_cjk(text):
    return all(0x2E80 <= ord(ch) <= 0xA4CF or 0xFE30 <= ord(ch) <= 0xFE4F
               or 0x20000 <= ord(ch) <= 0x3FFFF for ch in text)


# ── 码表 ──
rows = []  # (编码, 字, 该编码下的词频)
for line in open(src, encoding="utf8"):
    if line.startswith("#"):
        continue
    cols = line.rstrip("\n").split("\t")
    if len(cols) < 3 or not cols[0] or not cols[1]:
        continue
    rows.append((cols[0], cols[1], int(cols[2])))

# 常用程度 = 这个字在所有编码里的最高词频。候选排序用它，不用"某个编码下的词频"：
# 比如「了」在 rl 下只有 256，按编码词频排会输给「簇」的 3205
popularity = defaultdict(int)
for code, char, freq in rows:
    popularity[char] = max(popularity[char], freq)

# 全码：一个字只有一个，由拆字决定；码表里它的其余编码都是简码（全码的前缀）。
# 取每个字最长的编码，一样长取词频高的
full_code = {}
for code, char, freq in rows:
    if char not in full_code or (len(code), freq) > full_code[char][:2]:
        full_code[char] = (len(code), freq, code)
full = {char: code for char, (_, _, code) in full_code.items()}

# 编码 -> 候选字，串成一个字符串。顺序：全码正好等于这个编码的字在前，其余（输入只是它们的简码）在后，
# 两段各自按字的常用程度降序
by_code = defaultdict(list)
for code, char, freq in rows:
    by_code[code].append(char)
codes = {}
for code, chars in by_code.items():
    codes[code] = "".join(sorted(chars, key=lambda char: (full.get(char) != code, -popularity[char])))

# 前缀索引：以 prefix 开头的每个编码贡献最常用的 8 个字，合并后去重。
# 按字的常用程度降序；相同的按编码字母序（保证顺序固定）。不看编码长度。
# 运行时把它接在"编码正好等于输入"的字后面、总共只显示 6 个候选，这里不用截断
prefix_pool = defaultdict(list)   # prefix -> [(编码, 字)]
for code, chars in by_code.items():
    for length in range(1, min(len(code), 4)):
        prefix_pool[code[:length]].extend((code, char) for char in chars[:8])
prefix = {}
for p, items in prefix_pool.items():
    seen, out = set(), []
    for code, char in sorted(items, key=lambda it: (-popularity[it[1]], it[0])):
        if char not in seen:
            seen.add(char)
            out.append(char)
    prefix[p] = "".join(out)

order = "".join(sorted(full, key=lambda char: -popularity[char]))

# ── 拆分表 ──
# 拆字理由：字 → 「石 m · 马 nm」这样的字根和它贡献的码。
# 规律：前几个字根各取一位主码，最后一个字根取"主码+小码"两位；四个字根时都只取一位；单个字根的字的编码是两位
split = {}
for line in open(roots_file, encoding="utf8"):
    if line.startswith("#"):
        continue
    cols = line.rstrip("\n").split("\t")
    if len(cols) != 3 or cols[0] not in full:
        continue
    roots = [r for r in cols[1].split(" ") if is_cjk(r)]
    code = cols[2]
    if not roots:
        continue
    if len(roots) == 1 and len(code) == 2:
        pairs = [(roots[0], code)]
    elif len(roots) <= 3 and len(code) == len(roots) + 1:
        pairs = list(zip(roots[:-1], code[: len(roots) - 1])) + [(roots[-1], code[len(roots) - 1:])]
    elif len(code) == len(roots):
        pairs = list(zip(roots, code))
    else:
        continue   # 对不上规律的条目不收
    split[cols[0]] = " · ".join(f"{root} {piece}" for root, piece in pairs)

# ── 官方字根图：键 -> "目 田t 牛n …"（字根后面跟的是它的小码，没有小码的只有字根）──
chart = {}
for line in open(chart_file, encoding="utf8"):
    if line.startswith("#") or "\t" not in line:
        continue
    key, roots = line.rstrip("\n").split("\t")
    chart[key] = " ".join(roots.split())

with open(dst, "wb") as f:
    plistlib.dump({
        "codes": codes,
        "prefix": prefix,
        "full": full,
        "order": order,
        "split": split,
        "chars": "".join(popularity),   # 码表里出现过的所有字（键盘的字根表页用）
        "rootChart": chart,
    }, f, fmt=plistlib.FMT_BINARY)
print(f"codes={len(codes)} prefix={len(prefix)} full={len(full)} order={len(order)} "
      f"split={len(split)} chart={sum(len(v.split()) for v in chart.values())} 字根")
