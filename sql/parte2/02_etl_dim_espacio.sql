-- =====================================================================
--  Parte 2 · Paso 2: Procedimiento ETL de dw.dim_espacio (SCD Tipo 2)
--  Crea el procedimiento stg.cargar_dim_espacio() y lo ejecuta.
--  Sin tablas temporales; seguro para CALL repetidos desde etl_run.sql.
-- =====================================================================

CREATE OR REPLACE PROCEDURE stg.cargar_dim_espacio()
LANGUAGE plpgsql
AS $$
BEGIN
    -- 1. Asegurar tabla de staging y vaciarla
    CREATE TABLE IF NOT EXISTS stg.espacio_limpio (
        id_espacio           INTEGER,
        titulo               VARCHAR(120),
        largo                NUMERIC,
        ancho                NUMERIC,
        alto                 NUMERIC,
        area_pie2            NUMERIC(12,2),
        volumen_pie3         NUMERIC(14,2),
        rango_tamano         VARCHAR(20),
        capacidad_total      SMALLINT,
        precio_mensual       NUMERIC(10,2),
        precio_por_pie2      NUMERIC(10,4),
        es_interior          BOOLEAN,
        es_climatizado       BOOLEAN,
        estado_publicacion   VARCHAR(30),
        num_fotos            SMALLINT,
        tiene_foto_principal BOOLEAN
    );
    TRUNCATE TABLE stg.espacio_limpio;

    -- 2. Extraer, calcular métricas derivadas y contar fotos
    INSERT INTO stg.espacio_limpio (
        id_espacio, titulo, largo, ancho, alto,
        area_pie2, volumen_pie3, rango_tamano,
        capacidad_total, precio_mensual, precio_por_pie2,
        es_interior, es_climatizado, estado_publicacion,
        num_fotos, tiene_foto_principal
    )
    WITH fotos_agg AS (
        SELECT
            id_espacio,
            COUNT(*)::SMALLINT                     AS num_fotos,
            COALESCE(BOOL_OR(es_principal), FALSE) AS tiene_foto_principal
        FROM oltp.foto_espacio
        GROUP BY id_espacio
    )
    SELECT
        e.id_espacio,
        LEFT(TRIM(e.titulo), 120),
        e.largo,
        e.ancho,
        e.alto,
        ROUND(e.largo * e.ancho, 2),
        CASE WHEN e.alto IS NOT NULL THEN ROUND(e.largo * e.ancho * e.alto, 2) ELSE NULL END,
        CASE
            WHEN (e.largo * e.ancho) < 100 THEN 'pequeño'
            WHEN (e.largo * e.ancho) < 250 THEN 'mediano'
            WHEN (e.largo * e.ancho) < 500 THEN 'grande'
            ELSE 'extra grande'
        END,
        e.capacidad_total,
        e.precio_mensual,
        CASE
            WHEN e.largo > 0 AND e.ancho > 0 THEN ROUND(e.precio_mensual / (e.largo * e.ancho), 4)
            ELSE NULL
        END,
        e.es_interior,
        e.es_climatizado,
        LOWER(TRIM(e.estado_publicacion)),
        COALESCE(f.num_fotos, 0)::SMALLINT,
        COALESCE(f.tiene_foto_principal, FALSE)
    FROM oltp.espacio e
    LEFT JOIN fotos_agg f ON f.id_espacio = e.id_espacio;

    -- 3. Auditoría y rechazos en stg.rechazos
    DELETE FROM stg.rechazos WHERE tabla = 'oltp.espacio';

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

    INSERT INTO stg.rechazos (tabla, id_origen, motivo)
    SELECT
        'oltp.espacio',
        id_espacio::VARCHAR,
        'espacio publicado sin foto principal (cargado con tiene_foto_principal = FALSE)'
    FROM stg.espacio_limpio
    WHERE estado_publicacion = 'publicado'
      AND NOT tiene_foto_principal;

    -- 4. SCD Tipo 2 · Paso A: Cerrar versiones vigentes si cambió precio_mensual o capacidad_total
    UPDATE dw.dim_espacio d
    SET
        fecha_fin = GREATEST(d.fecha_inicio, CURRENT_DATE - 1),
        es_actual = FALSE
    FROM stg.espacio_limpio s
    WHERE d.id_espacio = s.id_espacio
      AND d.es_actual = TRUE
      AND s.largo > 0 AND s.ancho > 0 AND (s.alto IS NULL OR s.alto > 0)
      AND s.capacidad_total > 0 AND s.precio_mensual > 0
      AND (
          d.precio_mensual     IS DISTINCT FROM s.precio_mensual
          OR d.capacidad_total IS DISTINCT FROM s.capacidad_total
      );

    -- 5. SCD Tipo 2 · Paso B: Insertar espacios nuevos ('1900-01-01') y nuevas versiones (CURRENT_DATE)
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
        END,
        DATE '9999-12-31',
        TRUE
    FROM stg.espacio_limpio s
    WHERE s.largo > 0 AND s.ancho > 0 AND (s.alto IS NULL OR s.alto > 0)
      AND s.capacidad_total > 0 AND s.precio_mensual > 0
      AND NOT EXISTS (
          SELECT 1 FROM dw.dim_espacio d
          WHERE d.id_espacio = s.id_espacio AND d.es_actual = TRUE
      );

    -- 6. SCD Tipo 1: Actualizar atributos descriptivos en la versión vigente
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
    FROM stg.espacio_limpio s
    WHERE d.id_espacio = s.id_espacio
      AND d.es_actual = TRUE
      AND s.largo > 0 AND s.ancho > 0 AND (s.alto IS NULL OR s.alto > 0)
      AND s.capacidad_total > 0 AND s.precio_mensual > 0
      AND (
          d.titulo                  IS DISTINCT FROM s.titulo
          OR d.largo                IS DISTINCT FROM s.largo
          OR d.ancho                IS DISTINCT FROM s.ancho
          OR d.alto                 IS DISTINCT FROM s.alto
          OR d.es_interior          IS DISTINCT FROM s.es_interior
          OR d.es_climatizado       IS DISTINCT FROM s.es_climatizado
          OR d.estado_publicacion   IS DISTINCT FROM s.estado_publicacion
          OR d.num_fotos            IS DISTINCT FROM s.num_fotos
          OR d.tiene_foto_principal IS DISTINCT FROM s.tiene_foto_principal
      );
END;
$$;

-- Ejecutar y verificar
CALL stg.cargar_dim_espacio();

SELECT
    COUNT(*)                                                                             AS total_filas_dw,
    COUNT(*) FILTER (WHERE es_actual)                                                    AS versiones_vigentes,
    COUNT(*) FILTER (WHERE NOT es_actual)                                                AS versiones_historicas,
    COUNT(*) FILTER (WHERE estado_publicacion = 'publicado' AND NOT tiene_foto_principal) AS publicados_sin_foto,
    (SELECT COUNT(*) FROM stg.rechazos WHERE tabla = 'oltp.espacio')                     AS registros_en_rechazos
FROM dw.dim_espacio;