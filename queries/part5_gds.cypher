// Частина 5 (додаткова). Graph Data Science: PageRank, Louvain, Dijkstra
// Neo4j 5.18 community + GDS 2.6.9 (встановлюється через NEO4J_PLUGINS)
// Запуск блоками (між блоками робилися скриншоти в Neo4j Browser):
//   docker exec -i neo4j_movielens cypher-shell -u neo4j -p password123 --format verbose < queries/part5_gds.cypher

// 5.1. PageRank на графі спільних високих оцінок фільмів

// ---------- Крок 1 (дано): ребра CO_RATED між фільмами ----------
// weight = скільки користувачів поставили ≥ 4 обом фільмам.
// Лишаємо 50 000 найсильніших пар серед фільмів з > 20 оцінками.
MATCH (m1:Movie)<-[r1:RATED]-(u:User)-[r2:RATED]->(m2:Movie)
WHERE r1.rating >= 4 AND r2.rating >= 4 AND id(m1) < id(m2)
WITH m1, m2, count(u) AS weight
WHERE size([(m1)<-[:RATED]-() | 1]) > 20 AND size([(m2)<-[:RATED]-() | 1]) > 20
WITH m1, m2, weight
ORDER BY weight DESC
LIMIT 50000
MERGE (m1)-[co:CO_RATED]-(m2)
SET co.weight = weight;

MATCH ()-[co:CO_RATED]->()
RETURN count(co) AS coRatedEdges, min(co.weight) AS minWeight, max(co.weight) AS maxWeight;

// ---------- Крок 2 (дано): проєкція в пам'ять GDS ----------
CALL gds.graph.project(
  'movieGraph',
  'Movie',
  {CO_RATED: {orientation: 'UNDIRECTED', properties: 'weight'}}
)
YIELD graphName, nodeCount, relationshipCount
RETURN graphName, nodeCount, relationshipCount;

// ---------- Крок 3: PageRank ----------
// 3a. Оцінка пам'яті перед запуском
CALL gds.pageRank.write.estimate('movieGraph', {
  writeProperty: 'pagerank', relationshipWeightProperty: 'weight'
})
YIELD requiredMemory
RETURN requiredMemory;

// 3b. Зважений PageRank: перехід по ребру пропорційний weight.
//     Пишемо в m.pagerank, щоб порівняти з популярністю (m.numRatings із частини 4).
CALL gds.pageRank.write('movieGraph', {
  maxIterations: 200,   // при 50 ітераціях didConverge = false, збігається на 88-й
  dampingFactor: 0.85,
  relationshipWeightProperty: 'weight',
  writeProperty: 'pagerank'
})
YIELD nodePropertiesWritten, ranIterations, didConverge
RETURN nodePropertiesWritten, ranIterations, didConverge;

// 3c. Топ-10 фільмів за PageRank + їхнє місце за кількістю оцінок
MATCH (m:Movie)
WITH m ORDER BY m.numRatings DESC
WITH collect(m) AS byPopularity
UNWIND range(0, size(byPopularity) - 1) AS i
WITH byPopularity[i] AS m, i + 1 AS popularityRank
WHERE m.pagerank IS NOT NULL
RETURN m.title AS title, m.year AS year,
       round(m.pagerank, 3) AS pagerank,
       m.numRatings AS numRatings, popularityRank,
       round(m.avgRating, 2) AS avgRating
ORDER BY m.pagerank DESC
LIMIT 10;

// 3d. Наскільки PageRank = популярність: перетин топ-50 і кореляція рангів (Спірмен)
MATCH (m:Movie) WHERE EXISTS { (m)-[:CO_RATED]-() }   // 794 фільми з ребрами; решта мають PR = 0.15
WITH collect(m) AS ms
WITH ms,
     apoc.coll.sortNodes(ms, 'pagerank') AS byPr,
     apoc.coll.sortNodes(ms, 'numRatings') AS byPop
WITH size(ms) AS n,
     [i IN range(0, size(ms) - 1) | {id: byPr[i].movieId, r: i}] AS prRanks,
     apoc.map.fromLists([x IN byPop | toString(x.movieId)], range(0, size(byPop) - 1)) AS popRank,
     [x IN byPr[0..50] | x.movieId] AS topPr,
     [x IN byPop[0..50] | x.movieId] AS topPop
WITH n, topPr, topPop,
     reduce(s = 0.0, x IN prRanks | s + (x.r - popRank[toString(x.id)])^2) AS d2
RETURN n AS moviesInGraph,
       size([x IN topPr WHERE x IN topPop]) AS top50Overlap,
       round(1 - 6 * d2 / (n * (n * n - 1)), 3) AS spearman;

// 3e. Фільми, у яких PageRank «перевищує» популярність:
//     ранг за PageRank набагато вищий, ніж ранг за кількістю оцінок
MATCH (m:Movie) WHERE EXISTS { (m)-[:CO_RATED]-() }   // 794 фільми з ребрами; решта мають PR = 0.15
WITH collect(m) AS ms
WITH apoc.coll.sortNodes(ms, 'pagerank') AS byPr, apoc.coll.sortNodes(ms, 'numRatings') AS byPop
WITH byPr, apoc.map.fromLists([x IN byPop | toString(x.movieId)], range(1, size(byPop))) AS popRank
UNWIND range(0, 99) AS i
WITH byPr[i] AS m, i + 1 AS prRank, popRank[toString(byPr[i].movieId)] AS popRank
WHERE popRank - prRank >= 40
RETURN m.title AS title, m.year AS year, prRank, popRank, m.numRatings AS numRatings,
       round(m.avgRating, 2) AS avgRating
ORDER BY prRank
LIMIT 10;

// 3f. І навпаки: популярні (багато оцінок), але з низьким PageRank
MATCH (m:Movie) WHERE EXISTS { (m)-[:CO_RATED]-() }
WITH collect(m) AS ms
WITH apoc.coll.sortNodes(ms, 'pagerank') AS byPr, apoc.coll.sortNodes(ms, 'numRatings') AS byPop
WITH byPop, apoc.map.fromLists([x IN byPr | toString(x.movieId)], range(1, size(byPr))) AS prRank
UNWIND range(0, 99) AS i
WITH byPop[i] AS m, i + 1 AS popRank, prRank[toString(byPop[i].movieId)] AS prRank
WHERE prRank - popRank >= 40
RETURN m.title AS title, m.year AS year, popRank, prRank, m.numRatings AS numRatings,
       round(m.avgRating, 2) AS avgRating
ORDER BY popRank
LIMIT 10;

// (тут знімалися скриншоти візуалізації CO_RATED у Neo4j Browser)

// ---------- Крок 4 (дано): прибирання ----------
CALL gds.graph.drop('movieGraph') YIELD graphName RETURN graphName;
MATCH ()-[co:CO_RATED]-() DELETE co;


// 5.2. Louvain: спільноти користувачів зі схожими смаками

// ---------- Ребра SIMILAR між користувачами ----------
// weight = кількість фільмів, які обидва оцінили на ≥ 4.
//
// Запит із шаблону одним шматком:
//   MATCH (u1:User)-[r1:RATED]->(m:Movie)<-[r2:RATED]-(u2:User)
//   WHERE r1.rating >= 4 AND r2.rating >= 4 AND id(u1) < id(u2)
//   WITH u1, u2, count(m) AS weight ORDER BY weight DESC LIMIT 50000
//   MERGE (u1)-[s:SIMILAR]-(u2) SET s.weight = weight;
// на heap 2G падає через 1:47 з
//   "dbms.memory.transaction.total.max threshold reached" (ліміт транзакції 1.4 GiB):
// для глобального ORDER BY треба тримати в пам'яті мільйони пар (u1, u2, weight).
//
// Тому та сама множина ребер будується у два кроки:
// (а) батчами по 50 користувачів u1 рахуємо пари й пишемо лише ті, де weight >= 100
//     (оцінка на вибірці кожного 30-го користувача: пар з weight >= 100 ≈ 99 тис.,
//      >= 150 ≈ 24 тис., тобто 50 000-не найсильніше ребро має вагу між 100 і 150);
// (б) видаляємо все, що не входить у топ-50 000 за вагою.
// Результат = ORDER BY weight DESC LIMIT 50000 із шаблону (з точністю до порядку при рівних вагах).
CALL apoc.periodic.iterate(
  "MATCH (u1:User) RETURN u1",
  "MATCH (u1)-[r1:RATED]->(m:Movie)<-[r2:RATED]-(u2:User)
   WHERE r1.rating >= 4 AND r2.rating >= 4 AND id(u1) < id(u2)
   WITH u1, u2, count(m) AS weight
   WHERE weight >= 100
   MERGE (u1)-[s:SIMILAR]-(u2)
   SET s.weight = weight",
  {batchSize: 50, parallel: false}
)
YIELD batches, total, timeTaken, failedOperations
RETURN batches, total, timeTaken, failedOperations;

MATCH ()-[s:SIMILAR]->() RETURN count(s) AS candidateEdges;

MATCH ()-[s:SIMILAR]->()
WITH s ORDER BY s.weight DESC
SKIP 50000
DELETE s;

MATCH ()-[s:SIMILAR]->()
RETURN count(s) AS similarEdges, min(s.weight) AS minWeight, max(s.weight) AS maxWeight;

MATCH (u:User) WHERE EXISTS { (u)-[:SIMILAR]-() }
RETURN count(u) AS usersWithSimilar;

// ---------- Проєкція ----------
CALL gds.graph.project(
  'userSimilarity',
  'User',
  {SIMILAR: {orientation: 'UNDIRECTED', properties: 'weight'}}
)
YIELD graphName, nodeCount, relationshipCount
RETURN graphName, nodeCount, relationshipCount;

// ---------- Louvain ----------
CALL gds.louvain.write('userSimilarity', {
  relationshipWeightProperty: 'weight',
  writeProperty: 'community'
})
YIELD communityCount, modularity, ranLevels, nodePropertiesWritten
RETURN communityCount, round(modularity, 4) AS modularity, ranLevels, nodePropertiesWritten;

// Розподіл розмірів спільнот (ізольовані користувачі без SIMILAR = спільноти з 1 вузла)
MATCH (u:User)
WITH u.community AS community, count(*) AS size
RETURN CASE
         WHEN size = 1 THEN '1 (ізольовані)'
         WHEN size < 10 THEN '2–9'
         WHEN size < 100 THEN '10–99'
         WHEN size < 1000 THEN '100–999'
         ELSE '1000+'
       END AS sizeBucket,
       count(*) AS communities, sum(size) AS users, min(size) AS minSize
ORDER BY minSize;

// Топ-10 найбільших спільнот + демографія
MATCH (u:User)
WITH u.community AS community, count(*) AS size,
     round(100.0 * sum(CASE WHEN u.gender = 'F' THEN 1 ELSE 0 END) / count(*), 1) AS pctFemale,
     round(avg(u.age), 1) AS avgAgeCode,
     round(avg(COUNT { (u)-[:RATED]->() }), 0) AS avgRatingsPerUser
WHERE size > 1
RETURN community, size, pctFemale, avgAgeCode, avgRatingsPerUser
ORDER BY size DESC
LIMIT 10;

// Топ-3 жанри кожної великої спільноти за фільмами з оцінкою ≥ 4.
// share = частка жанру серед усіх «≥4» оцінок спільноти;
// lift  = share / частка того ж жанру серед усіх «≥4» оцінок датасету.
// Сира частка майже скрізь дає Drama/Comedy/Action, тому відмінності видно саме по lift.
MATCH (:User)-[r:RATED]->(:Movie)-[:HAS_GENRE]->(g:Genre)
WHERE r.rating >= 4
WITH g.name AS genre, count(*) AS c
WITH collect({genre: genre, c: c}) AS rows, sum(c) AS total
UNWIND rows AS row
WITH apoc.map.fromPairs(collect([row.genre, 1.0 * row.c / total])) AS globalShare
MATCH (u:User)
WITH globalShare, u.community AS community, count(*) AS size
WHERE size >= 20
MATCH (u:User {community: community})-[r:RATED]->(:Movie)-[:HAS_GENRE]->(g:Genre)
WHERE r.rating >= 4
WITH globalShare, community, size, g.name AS genre, count(*) AS c
WITH globalShare, community, size, collect({genre: genre, c: c}) AS rows, sum(c) AS total
UNWIND rows AS row
WITH community, size, row.genre AS genre,
     1.0 * row.c / total AS share, (1.0 * row.c / total) / globalShare[row.genre] AS lift
ORDER BY community, lift DESC
WITH community, size,
     collect(genre + ' ×' + toString(round(lift, 2)))[0..3] AS topByLift
ORDER BY size DESC
RETURN community, size, topByLift;

// Те саме, але сирою часткою (без нормалізації) — для порівняння
MATCH (u:User)
WITH u.community AS community, count(*) AS size
WHERE size >= 20
MATCH (u:User {community: community})-[r:RATED]->(:Movie)-[:HAS_GENRE]->(g:Genre)
WHERE r.rating >= 4
WITH community, size, g.name AS genre, count(*) AS c
ORDER BY community, c DESC
WITH community, size, collect(genre)[0..3] AS topByShare
ORDER BY size DESC
RETURN community, size, topByShare;

// Найхарактерніші фільми кожної великої спільноти: частка членів, що оцінили ≥ 4,
// мінус та сама частка по всіх користувачах
MATCH (u:User)
WITH u.community AS community, count(*) AS size
WHERE size >= 20
MATCH (u:User {community: community})-[r:RATED]->(m:Movie)
WHERE r.rating >= 4
WITH community, size, m, count(*) AS c
WITH community, size, m,
     1.0 * c / size - 1.0 * COUNT { (m)<-[x:RATED]-() WHERE x.rating >= 4 } / 6040 AS overIndex
ORDER BY community, overIndex DESC
WITH community, size, collect(m.title + ' (' + m.year + ')')[0..3] AS signatureMovies
ORDER BY size DESC
RETURN community, size, signatureMovies;

// Перевірка: середня оцінка «фірмових» фільмів кожної спільноти в кожній спільноті
// (і по всіх користувачах). Якщо кластери осмислені — діагональ має бути найвищою.
UNWIND ['Die Hard', 'Lethal Weapon', 'Citizen Kane', 'Annie Hall', 'Fargo', 'Godfather, The'] AS t
MATCH (m:Movie {title: t})<-[r:RATED]-(u:User)
WITH m, round(avg(r.rating), 2) AS allUsers,
     round(avg(CASE WHEN u.community = 3271 THEN r.rating END), 2) AS c3271,
     round(avg(CASE WHEN u.community = 3840 THEN r.rating END), 2) AS c3840,
     round(avg(CASE WHEN u.community = 4276 THEN r.rating END), 2) AS c4276
RETURN m.title AS title, allUsers, c3271, c3840, c4276;

// Базова лінія для демографії: усі користувачі
MATCH (u:User)
RETURN round(100.0 * sum(CASE WHEN u.gender = 'F' THEN 1 ELSE 0 END) / count(*), 1) AS pctFemale,
       round(avg(u.age), 1) AS avgAgeCode,
       round(avg(COUNT { (u)-[:RATED]->() }), 0) AS avgRatingsPerUser;

CALL gds.graph.drop('userSimilarity') YIELD graphName RETURN graphName;

// ПРИМІТКА: за шаблоном тут мало б бути MATCH ()-[s:SIMILAR]-() DELETE s;
// але 5.3 використовує той самий граф SIMILAR, тому ребра видаляємо після 5.3.


// 5.3. Dijkstra: наскільки «тісний світ» серед користувачів

// Вартість ребра = 1 / weight: що схожіші користувачі, то «коротше» ребро.
MATCH ()-[s:SIMILAR]->() SET s.cost = 1.0 / s.weight;

CALL gds.graph.project(
  'userGraph',
  'User',
  {SIMILAR: {orientation: 'UNDIRECTED', properties: ['weight', 'cost']}}
)
YIELD graphName, nodeCount, relationshipCount
RETURN graphName, nodeCount, relationshipCount;

// Компоненти зв'язності: шлях існує лише всередині однієї компоненти
CALL gds.wcc.stats('userGraph')
YIELD componentCount, componentDistribution
RETURN componentCount, componentDistribution.max AS largestComponent,
       componentDistribution.p50 AS medianComponent;

// ---------- Обрана пара: периферійний користувач і найвіддаленіший від нього ----------
// a — перший користувач з єдиним ребром SIMILAR (периферія графа);
// b — вузол, найвіддаленіший від a за кількістю хопів (single-source Dijkstra без ваги).
// Потім між ними — Dijkstra з вагою cost = 1/weight і без ваги (мінімум хопів).
MATCH (a:User) WHERE COUNT { (a)-[:SIMILAR]-() } = 1
WITH a ORDER BY a.userId LIMIT 1
CALL gds.allShortestPaths.dijkstra.stream('userGraph', {sourceNode: a})
YIELD targetNode, nodeIds
WITH a, targetNode, size(nodeIds) - 1 AS hops
ORDER BY hops DESC, targetNode LIMIT 1
WITH a, gds.util.asNode(targetNode) AS b
CALL gds.shortestPath.dijkstra.stream('userGraph', {
  sourceNode: a, targetNode: b, relationshipWeightProperty: 'cost'
})
YIELD totalCost, nodeIds AS weightedPath
CALL gds.shortestPath.dijkstra.stream('userGraph', {sourceNode: a, targetNode: b})
YIELD nodeIds AS hopPath
RETURN a.userId AS source, b.userId AS target,
       size(weightedPath) - 2 AS intermediateWeighted,
       [n IN gds.util.asNodes(weightedPath) | n.userId] AS weightedPath,
       round(totalCost, 4) AS totalCost,
       size(hopPath) - 2 AS intermediateMinHops,
       [n IN gds.util.asNodes(hopPath) | n.userId] AS minHopPath;

// ---------- Кілька пар ----------
// 1–2 і 4–94 — пари з частини 3; 4277 — найактивніший користувач (571 «п'ятірка»);
// решта — по одному найменш зв'язаному члену різних спільнот Louvain.
// Агрегуючий підзапит (collect) завжди повертає рядок, тож пари без шляху теж видно
// (OPTIONAL CALL з'явився лише в Neo4j 5.24).
MATCH (x:User) WHERE x.community IN [3271, 3840, 4276]
WITH x.community AS c, x ORDER BY COUNT { (x)-[:SIMILAR]-() }, x.userId
WITH c, collect(x)[0].userId AS peripheral
WITH collect(peripheral) AS p
UNWIND [[1, 2], [4, 94], [4277, 1], [4277, p[0]], [p[0], p[1]], [p[1], p[2]], [p[0], p[2]]] AS pair
MATCH (a:User {userId: pair[0]}), (b:User {userId: pair[1]})
CALL {
  WITH a, b
  CALL gds.shortestPath.dijkstra.stream('userGraph', {
    sourceNode: a, targetNode: b, relationshipWeightProperty: 'cost'
  })
  YIELD nodeIds
  RETURN collect([n IN gds.util.asNodes(nodeIds) | n.userId]) AS paths
}
RETURN a.userId AS source, a.community AS srcComm, b.userId AS target, b.community AS tgtComm,
       CASE WHEN size(paths) = 0 THEN 'немає шляху' ELSE toString(size(paths[0]) - 2) END AS intermediate,
       paths[0] AS path;

// ---------- Середня довжина шляху: усі пари найбільшої компоненти ----------
// Без ваги (кожне ребро = 1 хоп), щоб рахувати саме «рукостискання».
// gds.alpha.allShortestPaths — BFS з кожного вузла; для 1 217 вузлів це ~1,5 млн пар.
CALL gds.alpha.allShortestPaths.stream('userGraph')
YIELD sourceNodeId, targetNodeId, distance
WHERE sourceNodeId < targetNodeId
WITH toInteger(distance) AS hops
RETURN count(*) AS pairs, round(avg(hops), 3) AS avgHops, max(hops) AS diameter,
       apoc.coll.frequencies(collect(hops)) AS distribution;

CALL gds.graph.drop('userGraph') YIELD graphName RETURN graphName;

// ---------- Візуалізація ----------
// Тимчасові лейбли спільнот, щоб Neo4j Browser розфарбував вузли за кластером Louvain
MATCH (u:User) WHERE u.community IN [3271, 3840, 4276]
CALL apoc.create.addLabels(u, ['C' + u.community]) YIELD node
RETURN count(node) AS labelled;

// Запити для Neo4j Browser (скриншоти в docs/screenshots/p5_2_*, p5_3_*):
//   MATCH p = (:User)-[s:SIMILAR]->(:User) WITH p, s ORDER BY s.weight DESC LIMIT 150 RETURN p;
//   MATCH (u:User) WHERE u.community IN [3271, 3840, 4276] AND u.userId % 25 = 0
//   WITH collect(u) AS us MATCH p = (a)-[:SIMILAR]-(b) WHERE a IN us AND b IN us RETURN p;
//   MATCH (a:User {userId: 19}), (b:User {userId: 97})
//   MATCH p = shortestPath((a)-[:SIMILAR*]-(b)) RETURN p;

// ---------- Прибирання ----------
MATCH (u:User) WHERE u.community IN [3271, 3840, 4276]
CALL apoc.create.removeLabels(u, ['C' + u.community]) YIELD node
RETURN count(node) AS unlabelled;
MATCH ()-[s:SIMILAR]-() DELETE s;
MATCH (u:User) REMOVE u.community;
