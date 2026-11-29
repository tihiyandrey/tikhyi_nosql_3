"""Конвертація MovieLens 1M (.dat, роздільник '::', Latin-1) у CSV (UTF-8) для LOAD CSV.

Використання:
    python convert.py [шлях_до_папки_ml-1m]   # за замовчуванням raw/ml-1m

Результат: import/movies.csv, import/users.csv, import/ratings.csv
"""
import csv
import sys
from pathlib import Path

SRC = Path(sys.argv[1]) if len(sys.argv) > 1 else Path("raw/ml-1m")
DST = Path("import")

# файл -> (заголовок CSV, функція, що перетворює список полів .dat у рядок CSV)
FILES = {
    "movies": (["movieId", "title", "genres"], lambda p: p),          # MovieID::Title::Genres
    "users": (["userId", "gender", "age", "occupation"], lambda p: p[:4]),  # Zip відкидаємо
    "ratings": (["userId", "movieId", "rating", "timestamp"], lambda p: p),
}


def convert(name: str, header: list[str], row_fn) -> int:
    n = 0
    with open(SRC / f"{name}.dat", encoding="latin-1") as fin, \
         open(DST / f"{name}.csv", "w", encoding="utf-8", newline="") as fout:
        # csv.writer сам бере в лапки назви з комами: "American President, The (1995)"
        writer = csv.writer(fout)
        writer.writerow(header)
        for line in fin:
            parts = line.rstrip("\n").split("::")
            writer.writerow(row_fn(parts))
            n += 1
    return n


def main() -> None:
    DST.mkdir(exist_ok=True)
    for name, (header, row_fn) in FILES.items():
        n = convert(name, header, row_fn)
        print(f"{name}.dat -> import/{name}.csv: {n} рядків")


if __name__ == "__main__":
    main()
