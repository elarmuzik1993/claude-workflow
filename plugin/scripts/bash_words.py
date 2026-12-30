"""Split a Bash command line into commands, for branch-guard.sh and merge-gate.sh.

shlex alone reads here-document bodies and comments as commands, and leaves a separator glued to
the word it touches (`merge 7;`). Imported by the Python inside those hooks, as ps_words.py is.
Python 3.9+, standard library.

Not a full parser: a command inside a quoted string or a here-document fed to a shell, or one
built at run time (a variable, eval), isn't seen.
"""

import re
import shlex

HEREDOC = re.compile(r"(?<!<)<<(?!<)(-?)\s*([\"']?)([A-Za-z_][A-Za-z0-9_]*)\2")
SEPARATORS = ";&|()\n"             # a line break ends a command, as `;` does
# A redirection and its file: 2>&1, >> log, &>/dev/null, <<'EOF'. A number is part of it only
# where a word starts (in `a2>x`, the 2 belongs to the word). Before `(` there is no file: >(tee x).
REDIRECT = re.compile(r"""
    (?: (?<![^\s;&|()]) [0-9]+ )?
    (?: &>>? | <<< | <<-? | <> | <& | >> | >\| | >& | [<>] )
    [ \t]*
    (?: \\. | '[^']*' | "(?:\\.|[^"\\])*" | [^\s;&|()<>'"\\] )*""", re.S | re.X)


def without_heredocs(command):
    lines, out, i = command.split("\n"), [], 0
    while i < len(lines):
        out.append(lines[i])
        end = i
        for dash, _, word in HEREDOC.findall(lines[i]):
            j = end + 1
            while j < len(lines) and (lines[j].lstrip("\t") if dash else lines[j]) != word:
                j += 1
            if j == len(lines):
                break                  # an opener with no closing line is left as it is
            end = j
        i = end + 1
    return "\n".join(out)


def without_comments(command):
    """Without comments, redirections and line continuations, as bash reads them outside quotes.
    shlex would let a comment swallow the line break after it, and split `2>&1` at the `&`."""
    out, quote, i = [], None, 0
    while i < len(command):
        c = command[i]
        if quote == "'":
            quote = None if c == "'" else quote
        elif c == "\\" and i + 1 < len(command):
            if command[i + 1] != "\n":
                out.append(command[i:i + 2])
            i += 2
            continue
        elif quote:
            quote = None if c == quote else quote
        elif c in "'\"":
            quote = c
        elif c == "#" and (not out or out[-1][-1] in " \t" + SEPARATORS):
            while i < len(command) and command[i] != "\n":
                i += 1
            continue
        else:
            redirect = REDIRECT.match(command, i)
            if redirect:
                out.append(" ")
                i = redirect.end()
                continue
        out.append(c)
        i += 1
    return "".join(out)


def flat(command):
    """All the words in one list, with ";" for whatever separates two commands. Raises
    ValueError on an unclosed quote."""
    lexer = shlex.shlex(without_comments(without_heredocs(command)), posix=True,
                        punctuation_chars=SEPARATORS)
    lexer.whitespace_split, lexer.whitespace, lexer.commenters = True, " \t\r", ""
    return [";" if token and set(token) <= set(SEPARATORS) else token for token in lexer]
