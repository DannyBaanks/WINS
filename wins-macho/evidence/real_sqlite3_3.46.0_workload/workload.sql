PRAGMA journal_mode=WAL;
CREATE TABLE t(id INTEGER PRIMARY KEY, grp TEXT, val INTEGER, note TEXT);
INSERT INTO t(grp,val,note) VALUES ('alpha',10,'x'),('beta',20,'y'),('alpha',-5,NULL);
UPDATE t SET val=val*2 WHERE grp='beta';
SELECT grp, count(*), sum(val), min(val), max(val) FROM t GROUP BY grp ORDER BY grp;
SELECT id, grp, val, sum(val) OVER (PARTITION BY grp ORDER BY id) FROM t ORDER BY id;
WITH RECURSIVE c(n) AS (SELECT 1 UNION ALL SELECT n+1 FROM c WHERE n<10) SELECT sum(n) FROM c;
SELECT hex(randomblob(4)) IS NOT NULL, typeof(val), length(note) FROM t LIMIT 2;
SELECT strftime('%Y', '2024-05-23'), json_extract('{"a":{"b":[1,2,3]}}','$.a.b[1]');
PRAGMA integrity_check;
.tables
.schema t
