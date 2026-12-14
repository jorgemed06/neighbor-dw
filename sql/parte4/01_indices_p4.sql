-- =====================================================================
--  Parte 2 · Paso 1: ETL de dw.dim_ubicacion
--  Limpia países, regiones abreviadas, ciudades (espacios, minúsculas,
--  abreviaturas y tildes) y reemplaza códigos postales nulos por 'Sin CP'.
--  Es re-ejecutable (idempotente).
--
--  Mejora (13/12): la carga está dentro del procedimiento stg.cargar_dim_ubicacion()
--  para que etl_run.sql pueda llamarla con CALL. Se agregaron las abreviaturas
--  LA, NYC y ATL, que INITCAP no corrige (quedarían como 'La', 'Nyc', 'Atl').
-- =====================================================================

CREATE OR REPLACE PROCEDURE stg.cargar_dim_ubicacion()
LANGUAGE plpgsql
AS $$
BEGIN
    -- 1. Capa de staging (limpieza y estandarización desde oltp.ubicacion)
    DROP TABLE IF EXISTS stg.ubicacion_limpia;

    CREATE TABLE stg.ubicacion_limpia AS
    SELECT
        id_ubicacion,

        -- Estandarizar país (corrige 'USA', 'EE.UU.', 'estados unidos')
        CASE UPPER(TRIM(pais))
            WHEN 'USA'            THEN 'Estados Unidos'
            WHEN 'EE.UU.'         THEN 'Estados Unidos'
            WHEN 'ESTADOS UNIDOS' THEN 'Estados Unidos'
            ELSE INITCAP(TRIM(pais))
        END AS pais,

        -- Estandarizar región / estado (expande abreviaturas de 2 letras)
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

        -- Estandarizar ciudad (abreviaturas, variantes, tildes, espacios y capitalización)
        CASE
            WHEN UPPER(TRIM(ciudad)) = 'ATL'                             THEN 'Atlanta'
            WHEN UPPER(TRIM(ciudad)) = 'CHI'                             THEN 'Chicago'
            WHEN UPPER(TRIM(ciudad)) = 'HOU'                             THEN 'Houston'
            WHEN UPPER(TRIM(ciudad)) = 'LA'                              THEN 'Los Angeles'
            WHEN UPPER(TRIM(ciudad)) = 'LV'                              THEN 'Las Vegas'
            WHEN TRIM(ciudad) IN ('Los Ángeles', 'los ángeles', 'LOS ÁNGELES') THEN 'Los Angeles'
            WHEN LOWER(TRIM(ciudad)) = 'new york city'                   THEN 'New York'
            WHEN UPPER(TRIM(ciudad)) = 'NYC'                             THEN 'New York'
            WHEN UPPER(TRIM(ciudad)) = 'PDX'                             THEN 'Portland'
            WHEN UPPER(TRIM(ciudad)) = 'PHX'                             THEN 'Phoenix'
            WHEN UPPER(TRIM(ciudad)) = 'SLC'                             THEN 'Salt Lake City'
            ELSE INITCAP(TRIM(ciudad))
        END AS ciudad,

        -- Reemplazar códigos postales nulos o vacíos por 'Sin CP'
        COALESCE(NULLIF(TRIM(codigo_postal), ''), 'Sin CP') AS codigo_postal
    FROM oltp.ubicacion;

    -- 2. Carga hacia el Data Warehouse (inserta nuevos o actualiza si ya existen)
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

-- Ejecutar la carga
CALL stg.cargar_dim_ubicacion();

-- 3. Verificación final
SELECT
    COUNT(*)                                         AS total_ubicaciones,
    COUNT(DISTINCT pais)                             AS paises_distintos,
    COUNT(DISTINCT region)                           AS regiones_distintas,
    COUNT(DISTINCT ciudad)                           AS ciudades_distintas,
    COUNT(*) FILTER (WHERE codigo_postal = 'Sin CP') AS sin_cp
FROM dw.dim_ubicacion;