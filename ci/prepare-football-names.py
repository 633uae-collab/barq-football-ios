"""Index the bundled CC0 Wikidata labels and FOTIQ's editorial spelling overrides."""
import csv
import gzip
import os
import sqlite3
import unicodedata
from pathlib import Path

root = Path(__file__).resolve().parent.parent
source = root / 'ci/names/football-names.tsv.gz'
target = root / 'BARQ/Resources/FootballNames.sqlite'
def key(text):
    return ''.join(c for c in unicodedata.normalize('NFKD', text).lower() if c.isalnum()).replace('ى','ي').replace('ة','ه')
def main():
    tmp = target.with_suffix('.sqlite.tmp')
    tmp.unlink(missing_ok=True)
    with sqlite3.connect(tmp) as db, gzip.open(source,'rt',encoding='utf-8') as stream:
        db.execute('CREATE TABLE names(kind TEXT,id INTEGER,en TEXT,ar TEXT,ek TEXT,ak TEXT)')
        db.executemany('INSERT INTO names VALUES(?,?,?,?,?,?)',
                       ((k,int(i),en,ar,key(en),key(ar)) for k,i,en,ar in csv.reader(stream,delimiter='\t',quoting=csv.QUOTE_NONE)))
        db.execute('CREATE INDEX by_id ON names(kind,id) WHERE id>0')
        db.execute('CREATE INDEX by_en ON names(kind,ek)')
        db.execute('CREATE INDEX by_ar ON names(ak)')
    os.replace(tmp,target)
if __name__ == '__main__': main()
