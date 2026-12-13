-- =====================================================================
--  sql/parte3/p3_06_kpis.sql · Parte 3 (Demanda)
--  Vistas materializadas para el dashboard "Ocupación y demanda" + consultas KPI
--
--  Las vistas materializadas guardan los totales ya calculados: el dashboard
--  consulta unos pocos cientos de filas en lugar de unir el hecho con 4 dimensiones
--  cada vez que alguien mueve un filtro.
--
--  DEPENDE DE:
--    dw.fact_ocupacion (P3) + dim_tiempo (P1) + dim_ubicacion, dim_espacio (P2)
--    dw.fact_pagos (P1) para la segunda vista (si todavía está vacía, la vista se
--    crea igual, sin filas; al cargar fact_pagos basta con refrescarla).
--
--  Refresco (al final del ETL, en etl_run.sql):   CALL stg.refrescar_kpis_p3();
-- =====================================================================

DROP MATERIALIZED VIEW IF EXISTS dw.mv_p3_ocupacion_mensual;
DROP MATERIALIZED VIEW IF EXISTS dw.mv_p3_demanda_categoria_plan;

-- ---------------------------------------------------------------------
-- MV 1: ocupación mensual por ciudad y tipo de espacio (fuente: fact_ocupacion)
-- La tasa se calcula en la consulta como SUM(cupos_ocupados) / SUM(capacidad),
-- nunca promediando tasas (promediar porcentajes da resultados incorrectos).
-- ---------------------------------------------------------------------
CREATE MATERIALIZED VIEW dw.mv_p3_ocupacion_mensual AS
SELECT
    t.anio,
    t.mes,
    t.anio_mes,
    u.pais,
    u.region,
    u.ciudad,
    e.es_interior,
    e.es_climatizado,
    COUNT(*)                   AS espacios,
    SUM(f.capacidad_total)     AS capacidad,
    SUM(f.cupos_ocupados)      AS cupos_ocupados,
    SUM(f.cupos_libres)        AS cupos_libres,
    SUM(f.reservas_activas)    AS reservas_activas,
    SUM(f.reservas_nuevas)     AS reservas_nuevas,
    SUM(f.reservas_canceladas) AS reservas_canceladas
FROM dw.fact_ocupacion f
JOIN dw.dim_tiempo    t ON t.sk_tiempo    = f.sk_tiempo
JOIN dw.dim_ubicacion u ON u.sk_ubicacion = f.sk_ubicacion
JOIN dw.dim_espacio   e ON e.sk_espacio   = f.sk_espacio
GROUP BY t.anio, t.mes, t.anio_mes, u.pais, u.region, u.ciudad, e.es_interior, e.es_climatizado;

CREATE INDEX ix_mv_p3_ocup_mes ON dw.mv_p3_ocupacion_mensual (anio_mes);

-- ---------------------------------------------------------------------
-- MV 2: demanda e ingresos por categoría y plan (fuente: fact_pagos, solo cobros exitosos)
-- "reservas" = reservas distintas que pagaron en ese mes.
-- ---------------------------------------------------------------------
CREATE MATERIALIZED VIEW dw.mv_p3_demanda_categoria_plan AS
SELECT
    t.anio,
    t.mes,
    t.anio_mes,
    u.region,
    u.ciudad,
    c.grupo,
    c.nombre_mostrar                AS categoria,
    p.nombre                        AS plan,
    p.tiene_plan,
    COUNT(*)                        AS cobros,
    COUNT(DISTINCT f.id_reserva)    AS reservas,
    SUM(f.cantidad_cupos)           AS cupos,
    SUM(f.monto_total)              AS ingresos,
    SUM(f.comision_plataforma)      AS comision_neighbor,
    SUM(CASE WHEN p.tiene_plan THEN p.costo_mensual ELSE 0 END) AS ingresos_planes
FROM dw.fact_pagos f
JOIN dw.dim_tiempo          t ON t.sk_tiempo    = f.sk_tiempo
JOIN dw.dim_ubicacion       u ON u.sk_ubicacion = f.sk_ubicacion
JOIN dw.dim_categoria_uso   c ON c.sk_categoria = f.sk_categoria
JOIN dw.dim_plan_proteccion p ON p.sk_plan      = f.sk_plan
WHERE f.estado_pago = 'exitoso'
GROUP BY t.anio, t.mes, t.anio_mes, u.region, u.ciudad, c.grupo, c.nombre_mostrar, p.nombre, p.tiene_plan;

CREATE INDEX ix_mv_p3_demanda_mes ON dw.mv_p3_demanda_categoria_plan (anio_mes);

-- ---------------------------------------------------------------------
-- Procedimiento de refresco (lo llama etl_run.sql al final)
-- ---------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE stg.refrescar_kpis_p3()
LANGUAGE plpgsql
AS $$
BEGIN
    REFRESH MATERIALIZED VIEW dw.mv_p3_ocupacion_mensual;
    REFRESH MATERIALIZED VIEW dw.mv_p3_demanda_categoria_plan;
END;
$$;

-- =====================================================================
--  CONSULTAS KPI (las mismas que usa la pantalla de la app)
-- =====================================================================

-- KPI 1 · Tasa de ocupación mensual (tendencia)
SELECT anio_mes,
       SUM(cupos_ocupados) AS cupos_ocupados,
       SUM(capacidad)      AS capacidad,
       ROUND(100.0 * SUM(cupos_ocupados) / NULLIF(SUM(capacidad), 0), 1) AS tasa_ocupacion_pct
FROM dw.mv_p3_ocupacion_mensual
GROUP BY anio_mes
ORDER BY anio_mes;

-- KPI 2 · Cupos libres por ciudad en el último mes cerrado (inventario disponible)
SELECT region, ciudad,
       SUM(capacidad)      AS capacidad,
       SUM(cupos_libres)   AS cupos_libres,
       ROUND(100.0 * SUM(cupos_ocupados) / NULLIF(SUM(capacidad), 0), 1) AS tasa_ocupacion_pct
FROM dw.mv_p3_ocupacion_mensual
WHERE anio_mes = (SELECT MAX(anio_mes) FROM dw.mv_p3_ocupacion_mensual)
GROUP BY region, ciudad
ORDER BY cupos_libres DESC
LIMIT 10;

-- KPI 3 · Reservas nuevas vs canceladas por mes y tasa de cancelación
SELECT anio_mes,
       SUM(reservas_nuevas)     AS nuevas,
       SUM(reservas_canceladas) AS canceladas,
       ROUND(100.0 * SUM(reservas_canceladas) / NULLIF(SUM(reservas_nuevas), 0), 1) AS tasa_cancelacion_pct
FROM dw.mv_p3_ocupacion_mensual
GROUP BY anio_mes
ORDER BY anio_mes;

-- KPI 4 · Ocupación interior vs exterior y climatizado (último año completo)
SELECT CASE WHEN es_interior THEN 'Interior' ELSE 'Exterior' END        AS tipo,
       CASE WHEN es_climatizado THEN 'Climatizado' ELSE 'Sin clima' END AS clima,
       ROUND(100.0 * SUM(cupos_ocupados) / NULLIF(SUM(capacidad), 0), 1) AS tasa_ocupacion_pct
FROM dw.mv_p3_ocupacion_mensual
WHERE anio = 2025
GROUP BY 1, 2
ORDER BY 3 DESC;

-- KPI 5 · Uso de planes de protección por año (% de cobros con plan)
SELECT anio,
       SUM(cobros) FILTER (WHERE tiene_plan)                              AS cobros_con_plan,
       SUM(cobros)                                                        AS cobros_totales,
       ROUND(100.0 * SUM(cobros) FILTER (WHERE tiene_plan) / SUM(cobros), 1) AS pct_con_plan,
       SUM(ingresos_planes)                                               AS ingresos_por_planes
FROM dw.mv_p3_demanda_categoria_plan
GROUP BY anio
ORDER BY anio;

-- KPI 6 · Ingresos por grupo y categoría (jerarquía grupo → categoría)
--          ROLLUP agrega subtotales por grupo y un total general
SELECT CASE WHEN GROUPING(grupo) = 1 THEN 'TOTAL' ELSE grupo END                 AS grupo,
       CASE WHEN GROUPING(categoria) = 1 THEN '(subtotal)' ELSE categoria END    AS categoria,
       SUM(ingresos)          AS ingresos,
       SUM(comision_neighbor) AS comision_neighbor,
       ROUND(100.0 * SUM(ingresos)
             / (SELECT SUM(ingresos) FROM dw.mv_p3_demanda_categoria_plan), 1)  AS pct_ingresos
FROM dw.mv_p3_demanda_categoria_plan
GROUP BY ROLLUP (grupo, categoria)
ORDER BY GROUPING(grupo), grupo, GROUPING(categoria) DESC, ingresos DESC;
