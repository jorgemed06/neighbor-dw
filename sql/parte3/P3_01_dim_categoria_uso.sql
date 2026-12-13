-- =====================================================================
--  sql/parte3/p3_01_dim_categoria_uso.sql · Parte 3 (Demanda)
--  ETL de dw.dim_categoria_uso desde oltp.categoria_uso
--
--  Jerarquía:  grupo  →  categoría
--     Artículos   → articulos
--     Vehículos   → vehiculo, remolque
--     Recreativos → rv_camper, embarcacion
--     Comercial   → sobredimensionado, flota
--
--  Tipo de dimensión: SCD tipo 1 (si cambia un nombre se sobrescribe; un catálogo
--  de categorías no necesita historial).
--  Se puede ejecutar varias veces: usa INSERT ... ON CONFLICT (upsert).
-- =====================================================================

CREATE OR REPLACE PROCEDURE stg.cargar_dim_categoria_uso()
LANGUAGE plpgsql
AS $$
BEGIN
    INSERT INTO dw.dim_categoria_uso (id_categoria, nombre, nombre_mostrar, grupo)
    SELECT
        c.id_categoria,
        LOWER(TRIM(c.nombre))                                    AS nombre,
        CASE LOWER(TRIM(c.nombre))
            WHEN 'articulos'         THEN 'Artículos'
            WHEN 'vehiculo'          THEN 'Vehículo'
            WHEN 'remolque'          THEN 'Remolque'
            WHEN 'rv_camper'         THEN 'RV / Camper'
            WHEN 'embarcacion'       THEN 'Embarcación'
            WHEN 'sobredimensionado' THEN 'Sobredimensionado'
            WHEN 'flota'             THEN 'Flota'
            ELSE INITCAP(REPLACE(TRIM(c.nombre), '_', ' '))      -- categorías nuevas
        END                                                      AS nombre_mostrar,
        CASE LOWER(TRIM(c.nombre))
            WHEN 'articulos'         THEN 'Artículos'
            WHEN 'vehiculo'          THEN 'Vehículos'
            WHEN 'remolque'          THEN 'Vehículos'
            WHEN 'rv_camper'         THEN 'Recreativos'
            WHEN 'embarcacion'       THEN 'Recreativos'
            WHEN 'sobredimensionado' THEN 'Comercial'
            WHEN 'flota'             THEN 'Comercial'
            ELSE 'Otros'
        END                                                      AS grupo
    FROM oltp.categoria_uso c
    ON CONFLICT (id_categoria) DO UPDATE
       SET nombre         = EXCLUDED.nombre,
           nombre_mostrar = EXCLUDED.nombre_mostrar,
           grupo          = EXCLUDED.grupo;
END;
$$;

-- Ejecutar la carga
CALL stg.cargar_dim_categoria_uso();

-- Verificación (esperado: 7 filas, 4 grupos)
SELECT sk_categoria, id_categoria, nombre, nombre_mostrar, grupo
FROM dw.dim_categoria_uso
ORDER BY grupo, sk_categoria;
