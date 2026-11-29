// Частина 3. Cypher-запити зростаючої складності
// Запуск: docker exec -i neo4j_movielens cypher-shell -u neo4j -p password123 --format verbose < queries/part3.cypher

// ---------- 3.1. Фільми жанру Thriller із середнім рейтингом > 4.0 ----------
// Мінімум 30 оцінок — запобіжник від фільмів з 1–2 оцінками «5», у яких середнє
// нічого не означає. Для Thriller у MovieLens 1M результат від порогу не змінюється
// (52 фільми з порогом і без), але, наприклад, для Drama відсікає 26 фільмів (192 -> 166),
// а для Documentary — 7 (29 -> 22).
MATCH (g:Genre {name: 'Thriller'})<-[:HAS_GENRE]-(m:Movie)<-[r:RATED]-(:User)
WITH m, avg(r.rating) AS avgRating, count(r) AS numRatings
WHERE numRatings >= 30 AND avgRating > 4.0
RETURN m.title AS title, m.year AS year,
       round(avgRating, 3) AS avgRating, numRatings
ORDER BY avgRating DESC, numRatings DESC
LIMIT 10;

// ---------- 3.2. Користувачі, які поставили «5» більш ніж 50 фільмам ----------
MATCH (u:User)-[r:RATED]->(:Movie)
WHERE r.rating = 5
WITH u, count(r) AS fives
WHERE fives > 50
RETURN u.userId AS userId, u.gender AS gender, u.age AS age, fives
ORDER BY fives DESC
LIMIT 10;

// скільки таких користувачів усього
MATCH (u:User)-[r:RATED]->(:Movie)
WHERE r.rating = 5
WITH u, count(r) AS fives
WHERE fives > 50
RETURN count(u) AS usersWithMoreThan50Fives;

// ---------- 3.3. Фільми, які обидва користувачі (1 і 2) оцінили на ≥ 4 ----------
MATCH (u1:User {userId: 1})-[r1:RATED]->(m:Movie)<-[r2:RATED]-(u2:User {userId: 2})
WHERE r1.rating >= 4 AND r2.rating >= 4
RETURN m.title AS title, m.year AS year, r1.rating AS user1, r2.rating AS user2
ORDER BY r1.rating + r2.rating DESC, title
LIMIT 10;

// ---------- 3.4. Жанри зі стабільно високими оцінками ----------
// «Стабільно» = високе середнє + мале стандартне відхилення + велика частка оцінок ≥ 4.
MATCH (g:Genre)<-[:HAS_GENRE]-(:Movie)<-[r:RATED]-(:User)
WITH g, avg(r.rating) AS avgRating, stDev(r.rating) AS sd, count(r) AS numRatings,
     sum(CASE WHEN r.rating >= 4 THEN 1 ELSE 0 END) AS high
RETURN g.name AS genre,
       round(avgRating, 3) AS avgRating,
       round(sd, 3) AS stdDev,
       numRatings,
       round(100.0 * high / numRatings, 1) AS pctHigh
ORDER BY avgRating DESC
LIMIT 10;

// ---------- 3.5. «Користувачі зі схожими смаками також дивилися» ----------
// 1) сусіди: 50 користувачів з найбільшою кількістю спільних фільмів,
//    які і цільовий користувач, і сусід оцінили на ≥ 4;
// 2) кандидати: фільми, які сусіди оцінили на ≥ 4, а цільовий ще не оцінював;
// 3) ранжування: скільки сусідів рекомендують, з вагою = схожість сусіда.
MATCH (target:User {userId: 1})-[r1:RATED]->(m:Movie)<-[r2:RATED]-(other:User)
WHERE r1.rating >= 4 AND r2.rating >= 4
WITH target, other, count(m) AS common
ORDER BY common DESC
LIMIT 50
MATCH (other)-[r:RATED]->(rec:Movie)
WHERE r.rating >= 4 AND NOT EXISTS { (target)-[:RATED]->(rec) }
WITH rec, count(other) AS neighbours, sum(common) AS score, avg(r.rating) AS avgNeighbourRating
RETURN rec.title AS title, rec.year AS year, neighbours, score,
       round(avgNeighbourRating, 2) AS avgNeighbourRating
ORDER BY score DESC, neighbours DESC
LIMIT 10;

// ---------- 3.6. Найкоротший ланцюжок між двома користувачами ----------
// Ребра RATED обходимо без напрямку: User -> Movie <- User -> Movie <- User ...
// a) користувачі 1 і 2 мають спільний фільм -> довжина 2
MATCH p = shortestPath((a:User {userId: 1})-[:RATED*..10]-(b:User {userId: 2}))
RETURN length(p) AS hops,
       [n IN nodes(p) | CASE WHEN n:User THEN 'User ' + n.userId ELSE n.title END] AS chain;

// b) пара без жодного спільного фільму -> довжина 4
//    (знайдена серед 177 найменш активних користувачів, див. README)
MATCH p = shortestPath((a:User {userId: 4})-[:RATED*..10]-(b:User {userId: 94}))
RETURN length(p) AS hops,
       [n IN nodes(p) | CASE WHEN n:User THEN 'User ' + n.userId ELSE n.title END] AS chain;

// скільки різних найкоротших ланцюжків існує для пари b)
MATCH p = allShortestPaths((a:User {userId: 4})-[:RATED*..10]-(b:User {userId: 94}))
RETURN length(p) AS hops, count(p) AS numShortestPaths;
