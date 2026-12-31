"""Сверяет строки из исходников с Localization/en.lproj. Запускает check-strings.sh.
С ключом --keys печатает все ключи, которые ищет программа."""
import json, pathlib, plistlib, re, subprocess, sys

root = pathlib.Path(__file__).resolve().parent
russian = re.compile("[А-Яа-яЁё]")
# Хранятся на диске или сравниваются, поэтому одинаковы на всех языках.
fixed = {"Авто ", "администратор", "гость", "local.okno.app/Из Windows",
         "удалить ", "удаление ", "деинсталл", "руководство пользователя"}

def table(path):
    data = subprocess.run(["plutil", "-convert", "xml1", "-o", "-", path], check=True, capture_output=True).stdout
    return plistlib.loads(data)

def literals(text):
    """Строковые литералы Swift: (строка файла, текст), подстановки заменены на §. Комментарии пропускаются."""
    found, i, n = [], 0, len(text)
    def string(i):
        start = i
        quote = '"""' if text.startswith('"""', i) else '"'
        i += len(quote); out = ""
        while not text.startswith(quote, i):
            if text.startswith("\\(", i):
                i, depth, out = i + 2, 1, out + "§"
                while depth:
                    if text[i] == '"': i = string(i); continue
                    depth += {"(": 1, ")": -1}.get(text[i], 0); i += 1
            elif text[i] == "\\": out += {"n": "\n", "t": "\t"}.get(text[i + 1], text[i + 1]); i += 2
            else: out += text[i]; i += 1
        found.append((text.count("\n", 0, start) + 1, out))
        return i + len(quote)
    while i < n:
        if text.startswith("//", i): i = text.find("\n", i) if "\n" in text[i:] else n
        elif text.startswith("/*", i): i = text.index("*/", i) + 2
        elif text[i] == '"': i = string(i)
        else: i += 1
    return found

spec = re.compile(r"%(?:(\d+)\$)?(@|lld|ld|d|llu|lu|u|lf|f|arg)")
def specs(text):
    return sorted((int(m[1]) if m[1] else i + 1, m[2]) for i, m in enumerate(spec.finditer(text.replace("%%", ""))))
def shape(key): return spec.sub("§", key).replace("%%", "%")

keys, errors = {}, []
# Фразы для Siri и «Команд» лежат в своём словаре, а подстановка в них записана как ${имя}.
phrases = table(root / "Localization/en.lproj/AppShortcuts.strings")
commands = {re.sub(r"\$\{\w+\}", "§", key) for key in [*phrases, *(k for k in table(root / "Localization/en.lproj/Localizable.strings") if "${" in k)]}
for file in sorted(pathlib.Path(sys.argv[1]).glob("*/*.stringsdata")):
    data = json.loads(file.read_text())
    source = pathlib.Path(data["source"])
    here = {}
    for item in data["tables"].get("Localizable", []):
        keys.setdefault(item["key"], f"{source.relative_to(root)}:{item['location']['startingLine']}")
        here.setdefault(shape(item["key"]), []).append(item["location"]["startingLine"])
    lines = source.read_text().split("\n")
    for line, text in literals(source.read_text()):
        if not russian.search(text) or text in fixed or "#include" in text or "debugLog(" in lines[line - 1]: continue
        if source.name == "Commands.swift" and text in commands: continue
        if not any(abs(line - l) <= 3 for l in here.get(text, [])):
            errors.append(f"не переводится: {source.relative_to(root)}:{line}: {text!r}")

if "--keys" in sys.argv:
    print("\n".join(sorted(json.dumps(k, ensure_ascii=False) + "\t" + v for k, v in keys.items())))
    sys.exit()
en = table(root / "Localization/en.lproj/Localizable.strings")
for key, where in keys.items():
    if russian.search(key) and key not in en: errors.append(f"нет перевода: {where}: {key!r}")
for key, value in en.items():
    if specs(key) != specs(value): errors.append(f"подстановки не совпадают: {key!r} → {value!r}")
    if russian.search(value): errors.append(f"перевод на русском: {value!r}")
    if key not in keys and "${" not in key: errors.append(f"лишний перевод: {key!r}")
print("\n".join(errors) if errors else f"Переводы в порядке: {len(en)}")
sys.exit(bool(errors))
