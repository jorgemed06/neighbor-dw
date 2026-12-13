-- =====================================================================
--  Parte 2 · Paso 3: Índices de dw.dim_ubicacion y dw.dim_espacio
--  - 1 índice compuesto geográfico en dim_ubicacion
--  - 2 índices parciales (WHERE es_actual) en dim_espacio
-- =====================================================================

-- Índice jerárquico para filtros por país, región y ciudad
CREATE INDEX IF NOT EXISTS idx_dim_ubicacion_geo
    ON dw.dim_ubicacion (pais, region, ciudad);

-- Índice único parcial: garantiza 1 sola versión vigente por espacio y acelera búsquedas SCD2
CREATE UNIQUE INDEX IF NOT EXISTS idx_dim_espacio_actual_id
    ON dw.dim_espacio (id_espacio)
    WHERE es_actual;

-- Índice parcial para filtros del dashboard sobre el inventario vigente
CREATE INDEX IF NOT EXISTS idx_dim_espacio_actual_filtros
    ON dw.dim_espacio (rango_tamano, es_interior, es_climatizado, estado_publicacion)
    WHERE es_actual;

-- Verificación: deben aparecer los 3 índices recién creados (junto a las PK)
SELECT tablename, indexname, indexdef
FROM pg_indexes
WHERE schemaname = 'dw'
  AND tablename IN ('dim_ubicacion', 'dim_espacio')
ORDER BY tablename, indexname;