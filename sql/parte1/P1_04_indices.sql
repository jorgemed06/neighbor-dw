-- =====================================================================
--  sql/parte1/P1_04_indices.sql · Parte 1 (Finanzas)
--  Índices de dw.fact_pagos
--
--  - B-tree en cada clave sk_ (menos sk_tiempo): aceleran los JOIN con las
--    dimensiones y los filtros del dashboard (por método, ciudad, espacio,
--    usuario...).
--  - BRIN en sk_tiempo: fact_pagos se carga ORDENADA por fecha, así que un
--    BRIN guarda solo el rango mín–máx de cada bloque de páginas. Ocupa una
--    fracción de lo que ocupa un B-tree y sirve igual para filtrar rangos de
--    fechas ("pagos de 2025", "último trimestre").
--  - Parcial sobre estado_pago <> 'exitoso': los KPIs de fallidos y
--    reembolsos solo miran ~7 % de las filas.
--
--  Se puede ejecutar varias veces.
-- =====================================================================

CREATE INDEX IF NOT EXISTS ix_fp_sk_metodo       ON dw.fact_pagos (sk_metodo);
CREATE INDEX IF NOT EXISTS ix_fp_sk_espacio      ON dw.fact_pagos (sk_espacio);
CREATE INDEX IF NOT EXISTS ix_fp_sk_ubicacion    ON dw.fact_pagos (sk_ubicacion);
CREATE INDEX IF NOT EXISTS ix_fp_sk_categoria    ON dw.fact_pagos (sk_categoria);
CREATE INDEX IF NOT EXISTS ix_fp_sk_plan         ON dw.fact_pagos (sk_plan);
CREATE INDEX IF NOT EXISTS ix_fp_sk_arrendatario ON dw.fact_pagos (sk_arrendatario);
CREATE INDEX IF NOT EXISTS ix_fp_sk_anfitrion    ON dw.fact_pagos (sk_anfitrion);

CREATE INDEX IF NOT EXISTS brin_fp_sk_tiempo     ON dw.fact_pagos USING BRIN (sk_tiempo);

CREATE INDEX IF NOT EXISTS ix_fp_no_exitosos     ON dw.fact_pagos (estado_pago)
    WHERE estado_pago <> 'exitoso';

ANALYZE dw.fact_pagos;

-- Evidencia 1: tamaño de cada índice (el BRIN es diminuto frente a un B-tree)
SELECT indexrelname AS indice,
       pg_size_pretty(pg_relation_size(indexrelid)) AS tamano
FROM pg_stat_user_indexes
WHERE relname = 'fact_pagos'
ORDER BY pg_relation_size(indexrelid) DESC;

-- Evidencia 2: consulta por rango de fechas usando el BRIN.
-- Con ~29 mil filas la tabla es pequeña y PostgreSQL puede preferir leerla
-- entera (Seq Scan). Para mostrar que el BRIN sí sirve, se desactiva el Seq
-- Scan solo para esta prueba: el plan debe decir "Bitmap Index Scan on brin_fp_sk_tiempo".
SET enable_seqscan = off;
EXPLAIN ANALYZE
SELECT SUM(monto_total)
FROM dw.fact_pagos
WHERE sk_tiempo BETWEEN 20260101 AND 20260331;
RESET enable_seqscan;
