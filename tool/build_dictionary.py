"""Builds assets/dictionary/wordnet.sqlite.gz from Princeton WordNet 3.0.

Usage (from the repository root):
    python -I tool/build_dictionary.py <WNdb-3.0 dict dir> <WordNet-3.0 dict dir with *.exc>

Download (once):
    https://wordnetcode.princeton.edu/3.0/WNdb-3.0.tar.gz      (data.* / index.*)
    https://wordnetcode.princeton.edu/3.0/WordNet-3.0.tar.gz   (*.exc)

Schema (read by lib/features/dictionary/data/dictionary.dart):
    synsets(id INTEGER PRIMARY KEY, pos TEXT, definition TEXT, examples TEXT)
        pos is n, v, a or r (adjective satellites are folded into a);
        examples are newline-separated.
    senses(lemma TEXT, synset INTEGER, rank INTEGER, PRIMARY KEY(lemma, synset))
        lemma is lower case with spaces; rank orders senses by frequency.
    exceptions(form TEXT, lemma TEXT, pos TEXT)   irregular forms (went -> go)
    meta(key TEXT PRIMARY KEY, value TEXT)

WordNet 3.0 Copyright 2006 by Princeton University. All rights reserved.
(Licence text: assets/dictionary/WORDNET_LICENSE.txt.)
"""

import gzip
import os
import re
import shutil
import sqlite3
import sys

POS_FILES = {'n': 'noun', 'v': 'verb', 'a': 'adj', 'r': 'adv'}


def parse_gloss(gloss):
    """'definition; "example one"; "example two"' -> (definition, [examples])."""
    examples = re.findall(r'"([^"]+)"', gloss)
    definition = gloss.split('; "')[0].split(' "')[0].strip().rstrip(';').strip()
    return definition, [e.strip() for e in examples if e.strip()]


def main(data_dir, exc_dir, out_path):
    tmp = out_path + '.tmp.sqlite'
    if os.path.exists(tmp):
        os.remove(tmp)
    db = sqlite3.connect(tmp)
    db.executescript(
        '''
        CREATE TABLE synsets (id INTEGER PRIMARY KEY, pos TEXT NOT NULL,
            definition TEXT NOT NULL, examples TEXT NOT NULL);
        CREATE TABLE senses (lemma TEXT NOT NULL, synset INTEGER NOT NULL,
            rank INTEGER NOT NULL, PRIMARY KEY (lemma, synset)) WITHOUT ROWID;
        CREATE TABLE exceptions (form TEXT NOT NULL, lemma TEXT NOT NULL,
            pos TEXT NOT NULL);
        CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);
        '''
    )

    ids = {}  # (pos, offset) -> id
    next_id = 1
    for pos, name in POS_FILES.items():
        with open(os.path.join(data_dir, 'data.' + name), encoding='latin-1') as f:
            for line in f:
                if line.startswith('  '):
                    continue  # licence header
                head, _, gloss = line.partition(' | ')
                parts = head.split()
                offset = parts[0]
                ss_type = parts[2]
                definition, examples = parse_gloss(gloss.strip())
                ids[(pos, offset)] = next_id
                db.execute(
                    'INSERT INTO synsets VALUES (?, ?, ?, ?)',
                    (next_id, 'a' if ss_type == 's' else ss_type,
                     definition, '\n'.join(examples)),
                )
                next_id += 1

    senses = 0
    for pos, name in POS_FILES.items():
        with open(os.path.join(data_dir, 'index.' + name), encoding='latin-1') as f:
            for line in f:
                if line.startswith('  '):
                    continue
                parts = line.split()
                lemma = parts[0].replace('_', ' ').lower()
                synset_cnt = int(parts[2])
                offsets = parts[-synset_cnt:]
                for rank, off in enumerate(offsets):
                    sid = ids.get((pos, off))
                    if sid is None:
                        continue
                    db.execute(
                        'INSERT OR IGNORE INTO senses VALUES (?, ?, ?)',
                        (lemma, sid, rank),
                    )
                    senses += 1

    for pos, name in POS_FILES.items():
        path = os.path.join(exc_dir, name + '.exc')
        with open(path, encoding='latin-1') as f:
            for line in f:
                parts = line.split()
                if len(parts) < 2:
                    continue
                form = parts[0].replace('_', ' ').lower()
                for lemma in parts[1:]:
                    db.execute(
                        'INSERT INTO exceptions VALUES (?, ?, ?)',
                        (form, lemma.replace('_', ' ').lower(), pos),
                    )

    db.execute('CREATE INDEX exceptions_form ON exceptions (form)')
    db.execute('CREATE INDEX senses_synset ON senses (synset)')  # synonyms
    db.executemany(
        'INSERT INTO meta VALUES (?, ?)',
        [('source', 'Princeton WordNet 3.0'), ('format', '1')],
    )
    db.commit()
    db.execute('VACUUM')
    db.close()

    with open(tmp, 'rb') as src, gzip.open(out_path, 'wb', compresslevel=9) as dst:
        shutil.copyfileobj(src, dst)
    raw = os.path.getsize(tmp)
    os.remove(tmp)
    print(f'synsets={next_id - 1} senses={senses} raw={raw} gz={os.path.getsize(out_path)}')


if __name__ == '__main__':
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    os.makedirs('assets/dictionary', exist_ok=True)
    main(sys.argv[1], sys.argv[2], 'assets/dictionary/wordnet.sqlite.gz')
