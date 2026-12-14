-- =====================================================================
--  Parte 2 · Paso 2: ETL de dw.dim_espacio (SCD Tipo 2)
--  Reglas:
--   - Calcula area_pie2, volumen_pie3, rango_tamano, precio_por_pie2,
--     num_fotos y tiene_foto_principal.
--   - Registra anomalías en stg.rechazos.
--   - SCD Tipo 2 sobre precio_mensual y capacidad_total:
--       * Primera versión: fecha_inicio = '1900-01-01'
--       * Versión vigente: fecha_fin = '9999-12-31', es_actual = TRUE
--   - Es re-ejecutable (idempotente).
--
--  Mejora (13/12): la carga está dentro del procedimiento stg.cargar_dim_espacio().
--   - etl_run.sql puede llamarla con CALL.
--   - La tabla temporal tmp_espacios_validos (ON COMMIT DROP) vive dentro de una
--     sola transacción, así que ya no falla si el script se ejecuta por partes.
-- =====================================================================

CREATE OR REPLACE PROCEDURE stg.cargar_dim_espacio()
LANGUAGE plpgsql
AS $$
BEGIN
    -- 1. Staging: extraer, calcular métricas y contar fotos por espacio
    DROP TABLE IF EXISTS stg.espacio_limpio;

    CREATE TABLE stg.espacio_limpio AS
    WITH fotos_agg AS (
        SELECT
            id_espacio,
            COUNT(*)::SMALLINT                      AS num_fotos,
            COALESCE(BOOL_OR(es_principal), FALSE)  AS tiene_foto_principal
        FROM oltp.foto_espacio
        GROUP BY id_espacio
    )
    SELECT
        e.id_espacio,
        LEFT(TRIM(e.titulo), 120)                                               AS titulo,
        e.largo,
        e.ancho,
        e.alto,
        ROUND(e.largo * e.ancho, 2)                                             AS area_pie2,
        CASE
            WHEN e.alto IS NOT NULL THEN ROUND(e.largo * e.ancho * e.alto, 2)
            ELSE NULL
        END                                                                     AS volumen_pie3,
        CASE
            WHEN (e.largo * e.ancho) < 100  THEN 'pequeño'
            WHEN (e.largo * e.ancho) < 250  THEN 'mediano'
            WHEN (e.largo * e.ancho) < 500  THEN 'grande'
            ELSE 'extra grande'
        END                                                                     AS rango_tamano,
        e.capacidad_total,
        e.precio_mensual,
        CASE
            WHEN e.largo > 0 AND e.ancho > 0
            THEN ROUND(e.precio_mensual / (e.largo * e.ancho), 4)
            ELSE NULL
        END                                                                     AS precio_por_pie2,
        e.es_interior,
        e.es_climatizado,
        LOWER(TRIM(e.estado_publicacion))                                       AS estado_publicacion,
        COALESCE(f.num_fotos, 0)::SMALLINT                                      AS num_fotos,
        COALESCE(f.tiene_foto_principal, FALSE)                                 AS tiene_foto_principal
    FROM oltp.espacio e
    LEFT JOIN fotos_agg f ON f.id_espacio = e.id_espacio;

    -- 2. Auditoría y rechazos en stg.rechazos (se limpia primero para no duplicar si se re-ejecuta)
    DELETE FROM stg.rechazos WHERE tabla = 'oltp.espacio';

    -- 2a. Registros inválidos (precios, medidas o capacidad <= 0) -> se rechazan
    INSERT INTO stg.rechazos (tabla, id_origen, motivo)
    SELECT
        'oltp.espacio',
        id_espacio::VARCHAR,
        'medidas, capacidad o precio_mensual <= 0'
    FROM stg.espacio_limpio
    WHERE largo <= 0
       OR ancho <= 0
       OR (alto IS NOT NULL AND alto <= 0)
       OR capacidad_total <= 0
       OR precio_mensual <= 0;

    -- 2b. Espacios publicados sin foto principal -> se auditan aquí y se cargan con tiene_foto_principal = FALSE
    INSERT INTO stg.rechazos (tabla, id_origen, motivo)
    SELECT
        'oltp.espacio',
        id_espacio::VARCHAR,
        'espacio publicado sin foto principal (cargado con tiene_foto_principal = FALSE)'
    FROM stg.espacio_limpio
    WHERE estado_publicacion = 'publicado'
      AND NOT tiene_foto_principal;

    -- Dejar solo los espacios matemáticamente válidos para cargar al DW
    DROP TABLE IF EXISTS tmp_espacios_validos;
    CREATE TEMP TABLE tmp_espacios_validos ON COMMIT DROP AS
    SELECT *
    FROM stg.espacio_limpio
    WHERE largo > 0
      AND ancho > 0
      AND (alto IS NULL OR alto > 0)
      AND capacidad_total > 0
      AND precio_mensual > 0;

    -- 3. SCD Tipo 2 · Paso A: Cerrar versiones vigentes donde cambió precio_mensual o capacidad_total
    UPDATE dw.dim_espacio d
    SET
        fecha_fin = GREATEST(d.fecha_inicio, CURRENT_DATE - 1),
        es_actual = FALSE
    FROM tmp_espacios_validos s
    WHERE d.id_espacio = s.id_espacio
      AND d.es_actual = TRUE
      AND (
          d.precio_mensual  IS DISTINCT FROM s.precio_mensual
          OR d.capacidad_total IS DISTINCT FROM s.capacidad_total
      );

    -- 4. SCD Tipo 2 · Paso B: Insertar espacios nuevos ('1900-01-01') y nuevas versiones (CURRENT_DATE)
    INSERT INTO dw.dim_espacio (
        id_espacio, titulo, largo, ancho, alto,
        area_pie2, volumen_pie3, rango_tamano,
        capacidad_total, precio_mensual, precio_por_pie2,
        es_interior, es_climatizado, estado_publicacion,
        num_fotos, tiene_foto_principal,
        fecha_inicio, fecha_fin, es_actual
    )
    SELECT
        s.id_espacio, s.titulo, s.largo, s.ancho, s.alto,
        s.area_pie2, s.volumen_pie3, s.rango_tamano,
        s.capacidad_total, s.precio_mensual, s.precio_por_pie2,
        s.es_interior, s.es_climatizado, s.estado_publicacion,
        s.num_fotos, s.tiene_foto_principal,
        CASE
            WHEN EXISTS (SELECT 1 FROM dw.dim_espacio d_prev WHERE d_prev.id_espacio = s.id_espacio)
            THEN CURRENT_DATE
            ELSE DATE '1900-01-01'
        END                AS fecha_inicio,
        DATE '9999-12-31'  AS fecha_fin,
        TRUE               AS es_actual
    FROM tmp_espacios_validos s
    WHERE NOT EXISTS (
        SELECT 1
        FROM dw.dim_espacio d
        WHERE d.id_espacio = s.id_espacio
          AND d.es_actual = TRUE
    );

    -- 5. SCD Tipo 1: Actualizar atributos descriptivos que no generan nueva versión histórica
    UPDATE dw.dim_espacio d
    SET
        titulo               = s.titulo,
        largo                = s.largo,
        ancho                = s.ancho,
        alto                 = s.alto,
        area_pie2            = s.area_pie2,
        volumen_pie3         = s.volumen_pie3,
        rango_tamano         = s.rango_tamano,
        precio_por_pie2      = s.precio_por_pie2,
        es_interior          = s.es_interior,
        es_climatizado       = s.es_climatizado,
        estado_publicacion   = s.estado_publicacion,
        num_fotos            = s.num_fotos,
        tiene_foto_principal = s.tiene_foto_principal
    FROM tmp_espacios_validos s
    WHERE d.id_espacio = s.id_espacio
      AND d.es_actual = TRUE
      AND (
          d.titulo               IS DISTINCT FROM s.titulo
          OR d.largo             IS DISTINCT FROM s.largo
          OR d.ancho             IS DISTINCT FROM s.ancho
          OR d.alto              IS DISTINCT FROM s.alto
          OR d.es_interior       IS DISTINCT FROM s.es_interior
          OR d.es_climatizado    IS DISTINCT FROM s.es_climatizado
          OR d.estado_publicacion IS DISTINCT FROM s.estado_publicacion
          OR d.num_fotos         IS DISTINCT FROM s.num_fotos
          OR d.tiene_foto_principal IS DISTINCT FROM s.tiene_foto_principal
      );
END;
$$;

-- Ejecutar la carga
CALL stg.cargar_dim_espacio();

-- 6. Verificación final
SELECT
    COUNT(*)                                                                 AS total_filas_dw,
    COUNT(*) FILTER (WHERE es_actual)                                        AS versiones_vigentes,
    COUNT(*) FILTER (WHERE NOT es_actual)                                    AS versiones_historicas,
    COUNT(*) FILTER (WHERE estado_publicacion = 'publicado' AND NOT tiene_foto_principal) AS publicados_sin_foto,
    (SELECT COUNT(*) FROM stg.rechazos WHERE tabla = 'oltp.espacio')         AS registros_en_rechazos
FROM dw.dim_espacio;