#!/usr/bin/env python3
"""Writes Sources/KeychronModels.swift from Keychron's published firmware source.

Every keyboard in Keychron's Ultra 8K series runs the same firmware and takes the same lighting
commands; what differs is where the lights are. The firmware describes that for each model in
app/boards/shields/keychron_*/ :
  *.conf                the USB product id and name
  rgb_matrix_config.h   the light under each position of the key matrix, and where each light sits
  *.overlay             which matrix position each key of the key map is wired to
  *.keymap              what each key sends (Mac layer first, Windows layer third)

Usage:
  git clone --depth 1 -b rtl8762g https://github.com/Keychron/zmk
  tools/make-keychron-models.py zmk/app/boards/shields > Sources/KeychronModels.swift
"""
import os
import re
import sys

# ZMK key name -> (key id in this app, USB keyboard usage). The id names the key by its Windows legend.
KEYS = {
    "ESC": ("esc", 41), "ESCAPE": ("esc", 41), "GRAVE": ("grave", 53), "MINUS": ("minus", 45), "EQUAL": ("equals", 46),
    "BSPC": ("backspace", 42), "BACKSPACE": ("backspace", 42), "TAB": ("tab", 43),
    "LBKT": ("lbracket", 47), "RBKT": ("rbracket", 48), "BSLH": ("backslash", 49), "BACKSLASH": ("backslash", 49),
    "CLCK": ("caps", 57), "CAPS": ("caps", 57), "CAPSLOCK": ("caps", 57), "SEMI": ("semicolon", 51), "SQT": ("quote", 52),
    "RET": ("enter", 40), "ENTER": ("enter", 40), "RETURN": ("enter", 40),
    "LSHFT": ("lshift", 225), "LSHIFT": ("lshift", 225), "COMMA": ("comma", 54), "DOT": ("period", 55), "PERIOD": ("period", 55),
    "FSLH": ("slash", 56), "SLASH": ("slash", 56), "RSHFT": ("rshift", 229), "RSHIFT": ("rshift", 229),
    "LCTRL": ("lctrl", 224), "LCTL": ("lctrl", 224), "LALT": ("lalt", 226), "LGUI": ("win", 227), "LCMD": ("win", 227), "LWIN": ("win", 227),
    "SPACE": ("space", 44), "RALT": ("ralt", 230), "RGUI": ("rwin", 231), "RCMD": ("rwin", 231), "RWIN": ("rwin", 231),
    "RCTRL": ("rctrl", 228), "RCTL": ("rctrl", 228), "K_APP": ("menu", 101), "K_CMENU": ("menu", 101), "K_APPLICATION": ("menu", 101),
    "UP": ("up", 82), "DOWN": ("down", 81), "LEFT": ("left", 80), "RIGHT": ("right", 79),
    "DEL": ("del", 76), "DELETE": ("del", 76), "INS": ("ins", 73), "INSERT": ("ins", 73), "HOME": ("home", 74), "END": ("end", 77),
    "PG_UP": ("pgup", 75), "PG_DN": ("pgdn", 78), "PAGE_UP": ("pgup", 75), "PAGE_DOWN": ("pgdn", 78),
    "PSCRN": ("prtsc", 70), "PRINTSCREEN": ("prtsc", 70), "SLCK": ("scroll", 71), "SCROLLLOCK": ("scroll", 71),
    "PAUSE_BREAK": ("pause", 72),
    "NON_US_BSLH": ("iso", 100), "NON_US_BACKSLASH": ("iso", 100), "NUBS": ("iso", 100), "NON_US_HASH": ("hash", 50), "NUHS": ("hash", 50),
    "KP_NUM": ("numlock", 83), "KP_NLCK": ("numlock", 83), "KP_NUMLOCK": ("numlock", 83),
    "KP_DIVIDE": ("kpdivide", 84), "KP_SLASH": ("kpdivide", 84), "KP_MULTIPLY": ("kpmultiply", 85), "KP_ASTERISK": ("kpmultiply", 85),
    "KP_MINUS": ("kpminus", 86), "KP_SUBTRACT": ("kpminus", 86), "KP_PLUS": ("kpplus", 87), "KP_ENTER": ("kpenter", 88),
    "KP_DOT": ("kpdot", 99), "KP_EQUAL": ("kpequals", 103),
    "INT_RO": ("ro", 135), "INT1": ("ro", 135), "INT_KANA": ("kana", 136), "INT2": ("kana", 136),
    "INT_YEN": ("yen", 137), "INT3": ("yen", 137), "INT_HENKAN": ("henkan", 138), "INT4": ("henkan", 138),
    "INT_MUHENKAN": ("muhenkan", 139), "INT5": ("muhenkan", 139),
    "LANG1": ("lang1", 144), "LANG2": ("lang2", 145), "LANG_HANGEUL": ("lang1", 144), "LANG_HANJA": ("lang2", 145),
}
for i, letter in enumerate("ABCDEFGHIJKLMNOPQRSTUVWXYZ"):
    KEYS[letter] = (letter.lower(), 4 + i)
for i in range(1, 10):
    KEYS[f"N{i}"] = (str(i), 29 + i)
    KEYS[f"NUMBER_{i}"] = (str(i), 29 + i)
    KEYS[f"KP_N{i}"] = (f"kp{i}", 88 + i)
    KEYS[f"KP_NUMBER_{i}"] = (f"kp{i}", 88 + i)
KEYS["N0"] = KEYS["NUMBER_0"] = ("0", 39)
KEYS["KP_N0"] = KEYS["KP_NUMBER_0"] = ("kp0", 98)
for i in range(1, 13):
    KEYS[f"F{i}"] = (f"f{i}", 57 + i)
for i in range(13, 25):
    KEYS[f"F{i}"] = (f"f{i}", 91 + i)

# Keys that are one unit wide on every board; the rest are measured from the lights around them.
ONE_UNIT = set("abcdefghijklmnopqrstuvwxyz0123456789") | {
    "esc", "grave", "minus", "equals", "lbracket", "rbracket", "semicolon", "quote", "comma", "period", "slash",
    "up", "down", "left", "right", "del", "ins", "home", "end", "pgup", "pgdn", "prtsc", "scroll", "pause", "knob",
    "iso", "hash", "yen", "ro", "numlock", "kpdivide", "kpmultiply", "kpminus", "kpdot", "kpequals",
} | {f"f{i}" for i in range(1, 25)} | {f"kp{i}" for i in range(1, 10)}


def strip_comments(text):
    text = re.sub(r"/\*.*?\*/", " ", text, flags=re.S)
    return re.sub(r"//[^\n]*", " ", text)


def setting(conf, name):
    found = re.search(rf"^{name}\s*=\s*(.+)$", conf, flags=re.M)
    return found.group(1).strip().strip('"') if found else None


def led_config(header):
    """Returns (matrix of light numbers or None, [(x, y)] for each light)."""
    body = strip_comments(header)
    start = body.index("g_led_config")
    body = body[body.index("{", start) + 1:]
    # The first brace group is the matrix, the second the positions.
    def group(text):
        depth, begin = 0, text.index("{")
        for at in range(begin, len(text)):
            depth += text[at] == "{"
            depth -= text[at] == "}"
            if depth == 0:
                return text[begin + 1:at], text[at + 1:]
        raise ValueError("unbalanced braces")
    matrix_text, rest = group(body)
    points_text, _ = group(rest)
    matrix = []
    for row in re.findall(r"\{([^{}]*)\}", matrix_text):
        cells = [cell.strip() for cell in row.split(",") if cell.strip()]
        matrix.append([int(cell) if cell.isdigit() else None for cell in cells])
    points = [(int(x), int(y)) for x, y in re.findall(r"\{\s*(\d+)\s*,\s*(\d+)\s*\}", points_text)]
    return matrix, points


def transform(overlay):
    """The matrix position of each key of the key map, in key-map order."""
    body = strip_comments(overlay)
    found = re.search(r"default_transform\s*:.*?map\s*=\s*<(.*?)>", body, flags=re.S)
    if not found:
        found = re.search(r"zmk,matrix-transform.*?map\s*=\s*<(.*?)>", body, flags=re.S)
    return [(int(r), int(c)) for r, c in re.findall(r"RC\(\s*(\d+)\s*,\s*(\d+)\s*\)", found.group(1))]


def layers(keymap):
    """Each layer of the key map as a list of bindings, e.g. ['kp', 'ESC']."""
    body = strip_comments(keymap)
    body = body[re.search(r"\bkeymap\s*\{", body).end():]
    out = []
    for block in re.findall(r"(?<!sensor-)bindings\s*=\s*<(.*?)>\s*;", body, flags=re.S):
        out.append([binding.split() for binding in block.split("&")[1:]])
    return out


def key_of(binding):
    """(id, usage) of a binding that sends one ordinary key, else None."""
    if len(binding) == 2 and binding[0] in ("kp", "uc"):
        return KEYS.get(binding[1])
    return None


def model(folder):
    name = os.path.basename(folder)
    read = lambda suffix: open(os.path.join(folder, suffix)).read()
    conf = read(name + ".conf")
    title = setting(conf, "CONFIG_ZMK_KEYBOARD_NAME")
    pid = int(setting(conf, "CONFIG_USB_DEVICE_PID"), 16)
    matrix, points = led_config(read("rgb_matrix_config.h"))
    count = int(re.search(r"RGB_MATRIX_LED_COUNT\s*\(?(\d+)", read("rgb_index.h")).group(1))
    if len(points) != count:
        raise ValueError(f"{len(points)} light positions for {count} lights")
    positions = transform(read(name + ".overlay"))
    maps = layers(read(name + ".keymap"))
    maps = [layer for layer in maps if len(layer) == len(positions)]
    if not maps:
        raise ValueError(f"no key map layer has the matrix's {len(positions)} keys")
    # The Mac layer comes first. The Windows layer is the next one that is mostly ordinary keys
    # (the layers between and after are what Fn brings up).
    mac = maps[0]
    plain = lambda layer: sum(1 for binding in layer if key_of(binding)) / len(layer)
    windows = next((layer for layer in maps[1:] if plain(layer) > 0.6), mac)

    keys, used, functions = [], set(), 0
    for index, (row, column) in enumerate(positions):
        if row >= len(matrix) or column >= len(matrix[row]) or matrix[row][column] is None:
            continue   # no light under this key
        led = matrix[row][column]
        named = key_of(windows[index]) or key_of(mac[index])
        sends = key_of(mac[index]) or key_of(windows[index])
        if named:
            key, usage = named[0], sends[1]
        elif windows[index][0] == "mo" or mac[index][0] == "mo":
            functions += 1
            key, usage = ("fn" if functions == 1 else f"fn{functions}"), -1
        elif "C_MUTE" in windows[index] and "C_MUTE" in mac[index]:
            key, usage = "knob", -1
        else:
            key, usage = f"key{led}", -1
        if key in used:
            key = f"{key}_{led}"
        used.add(key)
        # What the Mac legend says, where it differs from the Windows one the id is named after.
        legend = {"LALT": "opt", "RALT": "opt", "LCMD": "cmd", "RCMD": "cmd", "LGUI": "cmd", "RGUI": "cmd"}.get(mac[index][-1], "")
        keys.append({"id": key, "legend": legend, "row": row, "column": column, "led": led, "usage": usage,
                     "x": points[led][0], "y": points[led][1]})

    # One unit of key width in the firmware's coordinates. The positions are whole numbers, so it is
    # measured across a row of one-unit keys: 1 to =, else Q to P, else the usual step between lights.
    at = {key["id"]: key["x"] for key in keys}
    if "1" in at and "equals" in at:
        unit = (at["equals"] - at["1"]) / 11
    elif "q" in at and "p" in at:
        unit = (at["p"] - at["q"]) / 9
    else:
        steps = []
        for row in matrix:
            xs = sorted(points[led][0] for led in row if led is not None)
            steps += [right - left for left, right in zip(xs, xs[1:]) if 8 <= right - left <= 20]
        if len(steps) < 4:
            raise ValueError("could not find the width of a key from the light positions")
        unit = sorted(steps)[len(steps) // 2]
    for key in keys:
        key["center"] = key["x"] / unit + 0.5

    # Widths. A one-unit key is one unit; any other reaches as far as its neighbours allow, and takes
    # its usual width when that is close (a light is not always under the middle of a wide key).
    usual = {"tab": 1.5, "caps": 1.75, "lshift": 2.25, "enter": 2.25, "backspace": 2.0, "space": 6.25,
             "backslash": 1.5, "lctrl": 1.25, "win": 1.25, "lalt": 1.25}
    edge = max(key["center"] for key in keys) + 0.5
    for row in range(len(matrix)):
        line = sorted((key for key in keys if key["row"] == row), key=lambda key: key["center"])
        for at, key in enumerate(line):
            base = key["id"].split("_")[0]
            if base in ONE_UNIT:
                key["width"] = 1.0
                continue
            if at == 0 and len(line) > 1:
                # The first key of a row starts at the board's edge and ends where the next key begins.
                following = line[1]["center"] - 0.5
                key["width"] = min(max(round(following * 4) / 4, 1.0), 3.0)
                key["center"] = key["width"] / 2
                continue
            left = 2 * (key["center"] - line[at - 1]["center"]) - 1 if at else 2 * key["center"]
            right = 2 * (line[at + 1]["center"] - key["center"]) - 1 if at + 1 < len(line) else 2 * (edge - key["center"])
            width = min(max(round(min(left, right) * 4) / 4, 1.0), 8.0)
            key["width"] = usual[base] if base in usual and abs(usual[base] - width) <= 0.5 else width
        # Left edges: a key touches the one before it unless there is a real gap between them.
        end = 0.0
        for at, key in enumerate(line):
            left = key["center"] - key["width"] / 2
            if abs(left - end) < 0.2 or left < end:
                left = end
            else:
                left = max(end, round(left * 4) / 4)
            key["left"] = left
            end = left + key["width"]
    edge = max(key["left"] + key["width"] for key in keys)
    variant = name.rsplit("_", 1)[-1].upper()
    return {"folder": name, "title": title, "variant": variant, "pid": pid, "count": count, "rows": len(matrix),
            "columns": max(len(row) for row in matrix), "units": round(edge * 4) / 4, "keys": keys}


def main():
    shields = sys.argv[1]
    models, skipped, seen = [], [], {}
    for name in sorted(os.listdir(shields)):
        folder = os.path.join(shields, name)
        if not name.startswith("keychron_") or not os.path.isdir(folder):
            continue
        try:
            made = model(folder)
        except Exception as problem:   # a board without key lights, or one described differently
            skipped.append(f"{name}: {problem}")
            continue
        if not made["title"].startswith("Keychron"):
            skipped.append(f"{name}: sold under another name ({made['title']})")
        elif made["pid"] in seen:
            skipped.append(f"{name}: shares its product id with {seen[made['pid']]}")
        else:
            seen[made["pid"]] = name
            models.append(made)

    out = ["// Generated by tools/make-keychron-models.py from Keychron's firmware source",
           "// (github.com/Keychron/zmk, branch rtl8762g, app/boards/shields). Do not edit by hand.",
           "//",
           "// Each key is id:legend:row:column:light:usage:left:width, with left and width in hundredths of a key.",
           "",
           "extension KeychronModel {",
           "    static let generated: [KeychronModel] = ["]
    for made in models:
        keys = " ".join(
            f"{key['id']}:{key['legend']}:{key['row']}:{key['column']}:{key['led']}:{key['usage']}:"
            f"{round(key['left'] * 100)}:{round(key['width'] * 100)}" for key in made["keys"])
        out.append(f"        KeychronModel(productID: 0x{made['pid']:04x}, name: \"{made['title']}\", variant: \"{made['variant']}\", "
                   f"lights: {made['count']}, rows: {made['rows']}, columns: {made['columns']}, unitsWide: {made['units']},")
        out.append(f"                      keys: \"{keys}\"),")
    out += ["    ]", "}", ""]
    print("\n".join(out))
    for line in skipped:
        print("skipped " + line, file=sys.stderr)
    print(f"{len(models)} models", file=sys.stderr)


if __name__ == "__main__":
    main()
