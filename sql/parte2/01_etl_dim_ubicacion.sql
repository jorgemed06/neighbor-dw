-- =====================================================================
--  Parte 2 · Paso 1: Procedimiento ETL de dw.dim_ubicacion
--  Crea el procedimiento stg.cargar_dim_ubicacion() y lo ejecuta.
--  Es re-ejecutable (idempotente) y compatible con CALL desde etl_run.sql.
-- =====================================================================

CREATE OR REPLACE PROCEDURE stg.cargar_dim_ubicacion()
LANGUAGE plpgsql
AS $$
BEGIN
    -- 1. Asegurar tabla de staging y vaciarla para la carga
    CREATE TABLE IF NOT EXISTS stg.ubicacion_limpia (
        id_ubicacion  INTEGER,
        pais          VARCHAR(100),
        region        VARCHAR(100),
        ciudad        VARCHAR(100),
        codigo_postal VARCHAR(20)
    );
    TRUNCATE TABLE stg.ubicacion_limpia;

    -- 2. Limpieza y estandarización desde oltp.ubicacion
    INSERT INTO stg.ubicacion_limpia (id_ubicacion, pais, region, ciudad, codigo_postal)
    SELECT
        id_ubicacion,
        CASE UPPER(TRIM(pais))
            WHEN 'USA'            THEN 'Estados Unidos'
            WHEN 'EE.UU.'         THEN 'Estados Unidos'
            WHEN 'ESTADOS UNIDOS' THEN 'Estados Unidos'
            ELSE INITCAP(TRIM(pais))
        END AS pais,
        CASE UPPER(TRIM(region))
            WHEN 'AZ' THEN 'Arizona'
            WHEN 'CA' THEN 'California'
            WHEN 'CO' THEN 'Colorado'
            WHEN 'FL' THEN 'Florida'
            WHEN 'GA' THEN 'Georgia'
            WHEN 'IL' THEN 'Illinois'
            WHEN 'MA' THEN 'Massachusetts'
            WHEN 'NC' THEN 'North Carolina'
            WHEN 'NV' THEN 'Nevada'
            WHEN 'NY' THEN 'New York'
            WHEN 'OR' THEN 'Oregon'
            WHEN 'TN' THEN 'Tennessee'
            WHEN 'TX' THEN 'Texas'
            WHEN 'UT' THEN 'Utah'
            WHEN 'WA' THEN 'Washington'
            ELSE INITCAP(TRIM(region))
        END AS region,
        CASE
            WHEN UPPER(TRIM(ciudad)) = 'CHI'                                    THEN 'Chicago'
            WHEN UPPER(TRIM(ciudad)) = 'HOU'                                    THEN 'Houston'
            WHEN UPPER(TRIM(ciudad)) = 'LV'                                     THEN 'Las Vegas'
            WHEN TRIM(ciudad) IN ('Los Ángeles', 'los ángeles', 'LOS ÁNGELES')  THEN 'Los Angeles'
            WHEN LOWER(TRIM(ciudad)) = 'new york city'                          THEN 'New York'
            WHEN UPPER(TRIM(ciudad)) = 'PDX'                                    THEN 'Portland'
            WHEN UPPER(TRIM(ciudad)) = 'PHX'                                    THEN 'Phoenix'
            WHEN UPPER(TRIM(ciudad)) = 'SLC'                                    THEN 'Salt Lake City'
            ELSE INITCAP(TRIM(ciudad))
        END AS ciudad,
        COALESCE(NULLIF(TRIM(codigo_postal), ''), 'Sin CP') AS codigo_postal
    FROM oltp.ubicacion;

    -- 3. Carga al Data Warehouse
    INSERT INTO dw.dim_ubicacion (id_ubicacion, pais, region, ciudad, codigo_postal)
    SELECT id_ubicacion, pais, region, ciudad, codigo_postal
    FROM stg.ubicacion_limpia
    ON CONFLICT (id_ubicacion) DO UPDATE SET
        pais          = EXCLUDED.pais,
        region        = EXCLUDED.region,
        ciudad        = EXCLUDED.ciudad,
        codigo_postal = EXCLUDED.codigo_postal;
END;
$$;

-- Ejecutar y verificar
CALL stg.cargar_dim_ubicacion();

SELECT
    COUNT(*)                                           AS total_ubicaciones,
    COUNT(DISTINCT pais)                               AS paises_distintos,
    COUNT(DISTINCT region)                             AS regiones_distintas,
    COUNT(DISTINCT ciudad)                             AS ciudades_distintas,
    COUNT(*) FILTER (WHERE codigo_postal = 'Sin CP')   AS sin_cp
FROM dw.dim_ubicacion;