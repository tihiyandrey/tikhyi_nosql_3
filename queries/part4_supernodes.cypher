// Частина 4. Пошук супервузлів
// Запуск: docker exec -i neo4j_movielens cypher-shell -u neo4j -p password123 --format verbose < queries/part4_supernodes.cypher

// ---------- 4.1. Розподіл ступенів по кожному лейблу ----------
// COUNT { (n)--() } читає лічильник ступеня з запису вузла (getDegree), ребра не обходить.
MATCH (n)
WITH labels(n)[0] AS label, COUNT { (n)--() } AS degree
RETURN label,
       count(*) AS nodes,
       min(degree) AS minDeg,
       percentileDisc(degree, 0.5) AS median,
       round(avg(degree), 1) AS avgDeg,
       percentileDisc(degree, 0.99) AS p99,
       max(degree) AS maxDeg
ORDER BY maxDeg DESC;

// ---------- 4.2. Топ-10 вузлів за ступенем (будь-який лейбл) ----------
MATCH (n)
WITH n, COUNT { (n)--() } AS degree
ORDER BY degree DESC
LIMIT 10
RETURN labels(n)[0] AS label,
       coalesce(n.title, n.name, 'User ' + toString(n.userId)) AS node,
       degree;

// ---------- 4.3. Аномалії: ступінь > середнє + 3σ всередині свого лейбла ----------
MATCH (n)
WITH labels(n)[0] AS label, n, COUNT { (n)--() } AS degree
WITH label, collect({n: n, d: degree}) AS rows, avg(degree) AS mu, stDev(degree) AS sigma
UNWIND rows AS row
WITH label, mu, sigma, row WHERE row.d > mu + 3 * sigma
RETURN label, round(mu + 3 * sigma) AS threshold, count(*) AS supernodes, max(row.d) AS maxDeg
ORDER BY label;

// ---------- 4.4. Жанри: прямий ступінь vs «ефективний» ----------
// У Genre лише HAS_GENRE (≤ 1 603 ребер), але будь-який запит «жанр -> фільми -> оцінки»
// розгортається у сотні тисяч ребер RATED.
MATCH (g:Genre)
WITH g, COUNT { (g)<-[:HAS_GENRE]-() } AS movies
MATCH (g)<-[:HAS_GENRE]-(:Movie)<-[r:RATED]-()
RETURN g.name AS genre, movies, count(r) AS ratingsBehindGenre
ORDER BY ratingsBehindGenre DESC
LIMIT 10;

// ---------- 4.5. Чому через супервузол повільніше: PROFILE двох однакових запитів ----------
// Однаковий запит, однакові індекси, різні стартові вузли: супервузол Drama і маленький Film-Noir.
PROFILE
MATCH (:Genre {name: 'Drama'})<-[:HAS_GENRE]-(m:Movie)<-[r:RATED]-()
RETURN count(r) AS ratings, avg(r.rating) AS avgRating;

PROFILE
MATCH (:Genre {name: 'Film-Noir'})<-[:HAS_GENRE]-(m:Movie)<-[r:RATED]-()
RETURN count(r) AS ratings, avg(r.rating) AS avgRating;

// Те саме для фільмів: найпопулярніший фільм vs фільм з однією оцінкою.
// «Хто ще дивився те саме, що й глядачі цього фільму» — 2 хопи від фільму.
PROFILE
MATCH (:Movie {movieId: 2858})<-[:RATED]-(u:User)-[:RATED]->(other:Movie)
RETURN count(DISTINCT other) AS reachableMovies;

PROFILE
MATCH (:Movie {movieId: 3460})<-[:RATED]-(u:User)-[:RATED]->(other:Movie)
RETURN count(DISTINCT other) AS reachableMovies;

// ---------- 4.6. Стратегія: денормалізовані агрегати замість обходу супервузла ----------
// Рахуємо один раз (і перераховуємо при нових оцінках), далі запити читають властивості.
MATCH (m:Movie)
OPTIONAL MATCH (m)<-[r:RATED]-()
WITH m, count(r) AS cnt, avg(r.rating) AS avgR
SET m.numRatings = cnt, m.avgRating = avgR;

CREATE INDEX movie_avg IF NOT EXISTS FOR (m:Movie) ON (m.avgRating);

// Жанр як додатковий лейбл фільму: (:Movie:Thriller) — фільтр по token lookup index,
// без проходу через вузол-хаб Genre.
MATCH (m:Movie)-[:HAS_GENRE]->(g:Genre)
CALL apoc.create.addLabels(m, [apoc.text.replace(g.name, '[^A-Za-z]', '')]) YIELD node
RETURN count(node) AS labelsAdded;

// Запит 3.1 в оригінальному вигляді — для порівняння
PROFILE
MATCH (g:Genre {name: 'Thriller'})<-[:HAS_GENRE]-(m:Movie)<-[r:RATED]-(:User)
WITH m, avg(r.rating) AS avgRating, count(r) AS numRatings
WHERE numRatings >= 30 AND avgRating > 4.0
RETURN m.title AS title, m.year AS year, round(avgRating, 3) AS avgRating, numRatings
ORDER BY avgRating DESC, numRatings DESC
LIMIT 10;

// Запит 3.1 у переписаному вигляді: 0 обходів RATED
PROFILE
MATCH (m:Movie:Thriller)
WHERE m.numRatings >= 30 AND m.avgRating > 4.0
RETURN m.title AS title, m.year AS year, round(m.avgRating, 3) AS avgRating, m.numRatings AS numRatings
ORDER BY avgRating DESC, numRatings DESC
LIMIT 10;

// ---------- 4.7. Прибирання жанрових лейблів ----------
// У цій роботі жанрові лейбли лише для демонстрації: прибираємо, щоб у Neo4j Browser
// вузли Movie не фарбувалися за випадковим жанром на візуалізаціях частини 5.
// Агрегати numRatings / avgRating лишаються — їх використовує частина 5.
MATCH (m:Movie)-[:HAS_GENRE]->(g:Genre)
CALL apoc.create.removeLabels(m, [apoc.text.replace(g.name, '[^A-Za-z]', '')]) YIELD node
RETURN count(node) AS labelsRemoved;
