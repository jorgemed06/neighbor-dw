-- =====================================================================
--  Parte 2 · Paso 5: Vistas de KPIs de Oferta (Inventario y Precios)
-- =====================================================================

-- 1. KPIs globales del inventario vigente y auditoría de fotos
CREATE OR REPLACE VIEW dw.v_p2_kpi_resumen AS
SELECT
    COUNT(*)                                                                             AS espacios_vigentes,
    COUNT(*) FILTER (WHERE estado_publicacion = 'publicado')                             AS espacios_publicados,
    SUM(capacidad_total)                                                                 AS capacidad_total_cupos,
    ROUND(AVG(precio_mensual), 2)                                                        AS precio_mensual_promedio,
    ROUND(AVG(precio_por_pie2), 4)                                                       AS precio_por_pie2_promedio,
    ROUND(AVG(area_pie2), 2)                                                             AS area_promedio_pie2,
    COUNT(*) FILTER (WHERE estado_publicacion = 'publicado' AND NOT tiene_foto_principal) AS publicados_sin_foto,
    ROUND(
        100.0 * COUNT(*) FILTER (WHERE estado_publicacion = 'publicado' AND NOT tiene_foto_principal)
        / NULLIF(COUNT(*) FILTER (WHERE estado_publicacion = 'publicado'), 0),
        2
    )                                                                                    AS pct_publicados_sin_foto,
    (SELECT COUNT(*) FROM dw.dim_espacio WHERE NOT es_actual)                            AS versiones_historicas_scd2
FROM dw.dim_espacio
WHERE es_actual = TRUE;

-- 2. Inventario y precios por región y ciudad
CREATE OR REPLACE VIEW dw.v_p2_inventario_ciudad AS
SELECT
    u.pais,
    u.region,
    u.ciudad,
    COUNT(*)                        AS espacios,
    SUM(e.capacidad_total)          AS capacidad_total,
    ROUND(AVG(e.area_pie2), 2)      AS area_promedio_pie2,
    ROUND(AVG(e.precio_mensual), 2) AS precio_mensual_promedio,
    ROUND(AVG(e.precio_por_pie2), 4) AS precio_por_pie2_promedio
FROM dw.dim_espacio e
JOIN oltp.espacio oe    ON oe.id_espacio = e.id_espacio
JOIN dw.dim_ubicacion u ON u.id_ubicacion = oe.id_ubicacion
WHERE e.es_actual = TRUE
GROUP BY u.pais, u.region, u.ciudad
ORDER BY espacios DESC;

-- 3. Comparativa de precios por tamaño, interior/exterior y climatización
CREATE OR REPLACE VIEW dw.v_p2_precios_tamano_clima AS
SELECT
    rango_tamano,
    es_interior,
    es_climatizado,
    COUNT(*)                         AS espacios,
    ROUND(AVG(precio_mensual), 2)    AS precio_mensual_promedio,
    ROUND(AVG(precio_por_pie2), 4)   AS precio_por_pie2_promedio,
    ROUND(MIN(precio_mensual), 2)    AS precio_minimo,
    ROUND(MAX(precio_mensual), 2)    AS precio_maximo
FROM dw.dim_espacio
WHERE es_actual = TRUE
GROUP BY rango_tamano, es_interior, es_climatizado
ORDER BY rango_tamano, es_interior DESC, es_climatizado DESC;

-- 4. Calidad del inventario: cobertura fotográfica por estado
CREATE OR REPLACE VIEW dw.v_p2_calidad_fotos AS
SELECT
    estado_publicacion,
    tiene_foto_principal,
    COUNT(*)                    AS espacios,
    ROUND(AVG(num_fotos), 2)    AS promedio_fotos
FROM dw.dim_espacio
WHERE es_actual = TRUE
GROUP BY estado_publicacion, tiene_foto_principal
ORDER BY estado_publicacion, tiene_foto_principal DESC;

-- 5. Historial SCD Tipo 2 (espacios con cambios de precio o capacidad)
CREATE OR REPLACE VIEW dw.v_p2_historial_scd2 AS
SELECT
    d.id_espacio,
    d.titulo,
    u.ciudad,
    d.precio_mensual,
    d.capacidad_total,
    d.precio_por_pie2,
    d.fecha_inicio,
    d.fecha_fin,
    d.es_actual
FROM dw.dim_espacio d
JOIN oltp.espacio oe    ON oe.id_espacio = d.id_espacio
JOIN dw.dim_ubicacion u ON u.id_ubicacion = oe.id_ubicacion
WHERE d.id_espacio IN (
    SELECT id_espacio
    FROM dw.dim_espacio
    GROUP BY id_espacio
    HAVING COUNT(*) > 1
)
ORDER BY d.id_espacio, d.fecha_inicio;

-- Verificación rápida
SELECT * FROM dw.v_p2_kpi_resumen;