"""Split a PowerShell command line into commands, for branch-guard.sh and merge-gate.sh.

shlex reads bash: there a backslash escapes and a backtick doesn't, the opposite of PowerShell,
so a Windows path or a here-string would hide the command after it. Imported by the Python inside
those hooks (run with -B, so no __pycache__ lands in the plugin). Python 3.9+, standard library.

Not a full parser: a command built at run time (a variable, Invoke-Expression) isn't seen, as in Bash.
"""

import re

HERE_STRING = re.compile(r"@(['\"])[ \t]*\n(.*?)\n\1@", re.S)
REDIRECT = re.compile(r"(?:[0-9]|\*)?>>?(&[0-9])?")
ASSIGNED = re.compile(r"\$[\w:]+[+]?=(.*)", re.S)
HOME = re.compile(r"\$(?:HOME|env:HOME|env:USERPROFILE|\{HOME\})(?=$|[\\/])", re.I)
CD = ("cd", "chdir", "sl", "set-location", "push-location", "pushd")
SEPARATORS = ";|&\n(){}"


def commands(text):
    """Each command as its list of words, in order. Quotes, escapes, comments and redirections
    are resolved; `git` and `gh` lose their path and .exe, and every way to change folder is `cd`."""
    text = text.replace("\r\n", "\n")
    found, words, word = [], [], None        # word: None between words, "" for an empty string
    skip = False                             # the next word is a redirection's file
    i = 0

    def end_word():
        nonlocal word, skip
        if word is not None and not skip:
            words.append(word)
        if word is not None:
            skip = False
        word = None

    while i < len(text):
        c = text[i]
        if word is None:
            m = HERE_STRING.match(text, i)
            if m:
                word, i = m.group(2), m.end()
                continue
            if text.startswith("<#", i):
                end = text.find("#>", i + 2)
                i = len(text) if end < 0 else end + 2
                continue
            if c == "#":
                end = text.find("\n", i)
                i = len(text) if end < 0 else end
                continue
            m = REDIRECT.match(text, i)
            if m:
                skip, i = not m.group(1), m.end()
                continue
        if c == "`" and i + 1 < len(text):
            if text[i + 1] == "\n":          # a line continuation
                end_word()
            else:
                word = (word or "") + text[i + 1]
            i += 2
        elif c in "'\"":
            word, i = quoted(text, i, word or "")
        elif c in SEPARATORS:
            end_word()
            found.append(words)
            words, skip = [], False
            i += 1
        elif c.isspace():
            end_word()
            i += 1
        else:
            word = (word or "") + c
            i += 1
    end_word()
    found.append(words)
    return [w for w in map(named, found) if w]


def quoted(text, i, word):
    """(word with the quoted string at i added, the index after it). A doubled quote is one."""
    quote, i = text[i], i + 1
    while i < len(text):
        if text[i] == quote:
            if text[i + 1:i + 2] != quote:
                return word, i + 1
            i += 1
        elif text[i] == "`" and quote == '"' and i + 1 < len(text):
            i += 1
        word += text[i]
        i += 1
    return word, i


def named(words):
    """The command without a leading assignment or call operator, and with a plain name."""
    if len(words) > 1 and words[0].startswith("$") and words[1] in ("=", "+="):
        words = words[2:]
    elif words and ASSIGNED.fullmatch(words[0]):
        words = [ASSIGNED.fullmatch(words[0]).group(1)] + words[1:]
    if words and words[0] == ".":
        words = words[1:]
    if not words:
        return []
    name = re.split(r"[\\/]", words[0])[-1].lower()
    if name.endswith(".exe"):
        name = name[:-4]
    if name in ("git", "gh"):
        return [name] + words[1:]
    if name in CD:
        folder = [w for w in words[1:] if not w.startswith("-")][:1]
        return ["cd"] + [HOME.sub("~", w).replace("\\", "/") for w in folder]
    return words


def flat(text):
    """All the words in one list, with ";" between commands."""
    out = []
    for words in commands(text):
        out += words + [";"]
    return out
