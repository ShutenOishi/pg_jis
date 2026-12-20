-- Compare the C prefix matcher with an independent SQL implementation.
BEGIN;
CREATE TEMP TABLE prefix_rules (src text PRIMARY KEY, dst text NOT NULL);
INSERT INTO prefix_rules VALUES
  ('a', '甲'), ('ab', '乙'), ('abh', '丙'), ('abcde', '丁'),
  ('日', '一'), ('日本', '二'), ('日本語', '三'), ('本語', '四'),
  ('葛', '五'), (U&'葛\+0E0100', '六'), ('😀', '七'), ('😀か', '八'),
  ('か', '九'), (U&'か\309A', '十'), ('x', ''), ('ɛ', 'X'),
  (repeat('a', 252)||'終b', '長');
INSERT INTO prefix_rules
SELECT '記'||lpad(i::text, 3, '0')||'録', '候補'
FROM generate_series(1, 256) AS s(i);

CREATE FUNCTION pg_temp.prefix_reference(src text) RETURNS text
LANGUAGE plpgsql STABLE STRICT AS $$
DECLARE
  remaining text := src;
  out text := '';
  r record;
BEGIN
  WHILE remaining <> '' LOOP
    SELECT p.src, p.dst INTO r
    FROM pg_temp.prefix_rules AS p
    WHERE starts_with(remaining COLLATE "C", p.src COLLATE "C")
    ORDER BY octet_length(p.src) DESC LIMIT 1;
    IF FOUND THEN
      out := out || r.dst;
      remaining := substr(remaining, char_length(r.src) + 1);
    ELSE
      out := out || left(remaining, 1);
      remaining := substr(remaining, 2);
    END IF;
  END LOOP;
  RETURN out;
END $$;

CREATE TEMP TABLE prefix_inputs (n integer PRIMARY KEY, src text);
INSERT INTO prefix_inputs VALUES
  (0, NULL), (1, ''), (2, 'ab'), (3, 'abcd'), (4, 'abcde'), (5, 'bh'),
  (6, U&'葛\+0E0100葛\FE00'), (7, U&'😀か\309Aɛ日本語日本本語記013録記0記999録x'),
  (8, repeat('a',252)||'終b'), (9, repeat('a',252)||'終'), (10, repeat('a',251)||'終b');
-- Deterministic strings with adjacent tokens that can merge into longer keys.
INSERT INTO prefix_inputs
SELECT i, string_agg(
  (ARRAY['a','b','abc','bh','de','日本','語','😀','か','x','ɛ',U&'葛\+0E0100',U&'\309A','記',
         lpad((i % 300)::text, 3, '0')||'録','山川'])[1 + get_byte(decode(md5(i||':'||j), 'hex'), 0) % 16],
  '' ORDER BY j)
FROM generate_series(11, 260) AS s(i) CROSS JOIN generate_series(1, 24) AS t(j)
GROUP BY i;

DO $$
DECLARE
  expected text[];
  inputs text[];
BEGIN
  SELECT array_agg(pg_temp.prefix_reference(src) ORDER BY n), array_agg(src ORDER BY n)
  INTO expected, inputs FROM prefix_inputs;
  IF jis_ext.replace_batch_from_table(inputs,'prefix_rules','src','dst') IS DISTINCT FROM expected
     OR EXISTS (SELECT FROM prefix_inputs
                WHERE jis_ext.replace_from_table(src,'prefix_rules','src','dst')
                       IS DISTINCT FROM pg_temp.prefix_reference(src))
  THEN RAISE EXCEPTION 'replacement differs from reference longest match'; END IF;
  IF (SELECT array_agg(scalar_position ORDER BY scalar_position)
      FROM jis_ext.preview_replace_from_table(U&'葛\+0E0100a😀か日本語','prefix_rules','src','dst'))
        IS DISTINCT FROM ARRAY[1,3,4,6]
     OR (SELECT array_agg(utf8_byte_position ORDER BY scalar_position)
         FROM jis_ext.preview_replace_from_table(U&'葛\+0E0100a😀か日本語','prefix_rules','src','dst'))
        IS DISTINCT FROM ARRAY[1,8,9,16]
  THEN RAISE EXCEPTION 'longest-match preview advanced incorrectly'; END IF;
END $$;
ROLLBACK;
