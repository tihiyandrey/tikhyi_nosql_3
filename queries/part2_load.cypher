// Частина 2. Завантаження MovieLens 1M у Neo4j
// Запуск: docker exec -i neo4j_movielens cypher-shell -u neo4j -p password123 < queries/part2_load.cypher
// Скрипт ідемпотентний: усюди MERGE, тому повторний запуск не створює дублікатів.

// ---------- 2.1. Constraints (= унікальні індекси) ДО завантаження ----------
// Кожен MERGE / MATCH за ключем без індексу — це повний перебір вузлів лейбла.
// Для 1 000 209 ребер це 2 млн повних сканів, тому індекси створюємо першими.
CREATE CONSTRAINT user_id IF NOT EXISTS FOR (u:User) REQUIRE u.userId IS UNIQUE;
CREATE CONSTRAINT movie_id IF NOT EXISTS FOR (m:Movie) REQUIRE m.movieId IS UNIQUE;
CREATE CONSTRAINT genre_name IF NOT EXISTS FOR (g:Genre) REQUIRE g.name IS UNIQUE;
// Range-індекс на рік — для фільтрів на кшталт «фільми 90-х»
CREATE INDEX movie_year IF NOT EXISTS FOR (m:Movie) ON (m.year);
// Індекс на властивість ребра: дозволяє шукати оцінки = 5 без обходу всіх RATED
CREATE INDEX rated_rating IF NOT EXISTS FOR ()-[r:RATED]-() ON (r.rating);
CALL db.awaitIndexes(300);

// ---------- 2.2. Вузли User (6 040) ----------
LOAD CSV WITH HEADERS FROM 'file:///users.csv' AS row
MERGE (u:User {userId: toInteger(row.userId)})
SET u.gender     = row.gender,
    u.age        = toInteger(row.age),
    u.occupation = toInteger(row.occupation);

// ---------- 2.3. Вузли Movie (3 883) + Genre (18) + ребра HAS_GENRE ----------
// Назва в датасеті має вигляд "Toy Story (1995)": рік виносимо в окрему
// числову властивість year, а з title його прибираємо.
LOAD CSV WITH HEADERS FROM 'file:///movies.csv' AS row
MERGE (m:Movie {movieId: toInteger(row.movieId)})
SET m.title = trim(apoc.text.replace(row.title, '\\s*\\((\\d{4})\\)$', '')),
    m.year  = toInteger(apoc.text.regexGroups(row.title, '\\((\\d{4})\\)$')[0][1])
WITH m, row
UNWIND split(row.genres, '|') AS genreName
MERGE (g:Genre {name: genreName})
MERGE (m)-[:HAS_GENRE]->(g);

// ---------- 2.4. Ребра RATED (1 000 209) батчами ----------
// Перший запит стрімить рядки CSV, другий виконується для кожного батча
// з 10 000 рядків в окремій транзакції — пам'ять не росте разом з обсягом.
// parallel: false — паралельні батчі одночасно додають ребра до тих самих
// вузлів (популярний фільм має тисячі оцінок у різних батчах), а створення
// ребра блокує обидва кінцеві вузли. Паралельно це дає lock contention і
// DeadlockDetectedException, а ребра з упалих батчів просто губляться.
CALL apoc.periodic.iterate(
  "LOAD CSV WITH HEADERS FROM 'file:///ratings.csv' AS row RETURN row",
  "MATCH (u:User  {userId:  toInteger(row.userId)})
   MATCH (m:Movie {movieId: toInteger(row.movieId)})
   MERGE (u)-[r:RATED]->(m)
   SET r.rating    = toInteger(row.rating),
       r.timestamp = toInteger(row.timestamp)",
  {batchSize: 10000, parallel: false}
)
YIELD batches, total, timeTaken, committedOperations, failedOperations, errorMessages
RETURN batches, total, timeTaken, committedOperations, failedOperations, errorMessages;

// ---------- 2.5. Перевірка ----------
MATCH (u:User) RETURN count(u) AS users;
MATCH (m:Movie) RETURN count(m) AS movies;
MATCH (g:Genre) RETURN count(g) AS genres;
MATCH ()-[r:RATED]->() RETURN count(r) AS ratings;
MATCH ()-[r:HAS_GENRE]->() RETURN count(r) AS has_genre;
