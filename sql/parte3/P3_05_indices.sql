-- =====================================================================
--  sql/parte3/p3_05_indices.sql · Parte 3 (Demanda)
--  Índices de dw.fact_ocupacion + comparación ANTES / DESPUÉS con EXPLAIN ANALYZE
--
--  Ejecutar DESPUÉS de p3_04_fact_ocupacion.sql.
--  Para el informe: tomar captura del plan ANTES (paso 2) y DESPUÉS (paso 4).
--
--  Índices de la Parte 3 y su justificación:
--   - PK (sk_tiempo, sk_espacio)          → ya existe (dw_ddl.sql). Sirve para filtrar
--                                           por rango de meses y garantiza una fila por
--                                           espacio-mes.
--   - ix_fact_ocup_ubicacion_tiempo       → el dashboard filtra casi siempre por
--     (sk_ubicacion, sk_tiempo)             ciudad/región y luego por meses. La columna
--                                           de igualdad (ubicación) va primero y la de
--                                           rango (tiempo) después.
--   - ix_fact_ocup_espacio (sk_espacio)   → la clave foránea hacia dim_espacio no tiene
--                                           índice automático en PostgreSQL; acelera el
--                                           join con dim_espacio (filtros interior /
--                                           climatizado) y el historial de un espacio.
--   - dim_categoria_uso y dim_plan_proteccion NO llevan índices extra: tienen 7 y 4
--     filas; un recorrido secuencial es más rápido que usar un índice.
-- =====================================================================

-- 1. Partimos sin los índices (para poder medir el "antes")
DROP INDEX IF EXISTS dw.ix_fact_ocup_ubicacion_tiempo;
DROP INDEX IF EXISTS dw.ix_fact_ocup_espacio;
ANALYZE dw.fact_ocupacion;

-- 2. ANTES: consulta típica del dashboard (ocupación mensual de una ciudad en un año)
EXPLAIN ANALYZE
SELECT t.anio_mes, u.ciudad,
       SUM(f.cupos_ocupados)  AS cupos_ocupados,
       SUM(f.capacidad_total) AS capacidad
FROM dw.fact_ocupacion f
JOIN dw.dim_tiempo    t ON t.sk_tiempo    = f.sk_tiempo
JOIN dw.dim_ubicacion u ON u.sk_ubicacion = f.sk_ubicacion
WHERE u.ciudad = 'Boston' AND t.anio = 2025
GROUP BY t.anio_mes, u.ciudad;
-- Esperado: "Seq Scan on fact_ocupacion" (recorre todas las filas)

-- 3. Crear los índices
CREATE INDEX ix_fact_ocup_ubicacion_tiempo ON dw.fact_ocupacion (sk_ubicacion, sk_tiempo);
CREATE INDEX ix_fact_ocup_espacio          ON dw.fact_ocupacion (sk_espacio);
ANALYZE dw.fact_ocupacion;

-- 4. DESPUÉS: la misma consulta
EXPLAIN ANALYZE
SELECT t.anio_mes, u.ciudad,
       SUM(f.cupos_ocupados)  AS cupos_ocupados,
       SUM(f.capacidad_total) AS capacidad
FROM dw.fact_ocupacion f
JOIN dw.dim_tiempo    t ON t.sk_tiempo    = f.sk_tiempo
JOIN dw.dim_ubicacion u ON u.sk_ubicacion = f.sk_ubicacion
WHERE u.ciudad = 'Boston' AND t.anio = 2025
GROUP BY t.anio_mes, u.ciudad;
-- Esperado: "Index Scan using ix_fact_ocup_ubicacion_tiempo" y menor Execution Time

-- 5. Listado de índices de la Parte 3 (evidencia)
SELECT indexname, indexdef
FROM pg_indexes
WHERE schemaname = 'dw' AND tablename = 'fact_ocupacion'
ORDER BY indexname;
