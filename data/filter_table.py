#!/usr/bin/env python3
"""从虎码官方单字全表 tiger_table.full.txt（编码⇥字⇥词频，近 10 万字）里筛出键盘用的字集，
写成 tiger_table.txt（同样的三列），再交给 build_index.py 建索引。

字集 = 常用字表 ∩ 规范汉字表：
- common_chars.txt：虎码社区沿用的常用字表（core2022，9767 字）
- standard_chars.txt：《通用规范汉字表》（8105 字）
常用字表里还夹着部首笔画（亠 亻 刂 冫）、日文汉字（桜 込 仏）、粤语字（嘅 嘢）、繁体和旧字形，
它们都不在规范汉字表里，取交集就都去掉了；不能用繁→简转换来判繁体，它会把 俱 著 藉 也转掉。

用法：python3 filter_table.py tiger_table.full.txt common_chars.txt standard_chars.txt tiger_table.txt
"""
import sys
from collections import defaultdict

src, common_file, standard_file, dst = sys.argv[1:5]


def read_chars(path):
    return {line.strip() for line in open(path, encoding="utf8") if len(line.strip()) == 1}


keep = read_chars(common_file) & read_chars(standard_file)
# 规范汉字表里有、但 iPhone 系统字体画不出的字（实测 macOS 同款字体）
keep -= set("𤭢𪨊𰻝")

rows, dropped = [], 0
for line in open(src, encoding="utf8"):
    code, char, freq = line.rstrip("\n").split("\t")
    # 兼容区汉字（U+F900–FAFF、U+2F800–2FA1F）：字形和某个普通字一模一样却是另一个字符（如 U+F9BA 看着就是「了」）
    cp = ord(char)
    if char not in keep or 0xF900 <= cp <= 0xFAFF or 0x2F800 <= cp <= 0x2FA1F:
        dropped += 1
        continue
    rows.append((code, char, freq))

with open(dst, "w", encoding="utf8") as f:
    for code, char, freq in rows:
        f.write(f"{code}\t{char}\t{freq}\n")

chars = {char for _, char, _ in rows}
missing = keep - chars
print(f"字集 {len(keep)}，码表里有 {len(chars)}（缺 {''.join(sorted(missing)) or '无'}），"
      f"条目 {len(rows)}，丢弃 {dropped}")
