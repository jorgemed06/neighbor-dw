-- =====================================================================
--  sql/parte3/p3_02_dim_plan_proteccion.sql · Parte 3 (Demanda)
--  ETL de dw.dim_plan_proteccion desde oltp.plan_proteccion
--
--  Limpieza principal: en oltp.reserva, id_plan es NULL cuando el cliente no
--  contrata plan. En el DW no se dejan claves nulas en la tabla de hechos, así que
--  se crea un miembro especial:  sk_plan = 0  →  'Sin Plan'.
--  Las tablas de hechos usan:  COALESCE(d.sk_plan, 0)
--
--  Jerarquía: tiene_plan → rango_cobertura → plan
--  Tipo de dimensión: SCD tipo 1. Se puede ejecutar varias veces (upsert).
-- =====================================================================

CREATE OR REPLACE PROCEDURE stg.cargar_dim_plan_proteccion()
LANGUAGE plpgsql
AS $$
BEGIN
    -- 1. Miembro especial 'Sin Plan' (clave fija 0)
    INSERT INTO dw.dim_plan_proteccion
           (sk_plan, id_plan, nombre, costo_mensual, cobertura_maxima, rango_cobertura, tiene_plan)
    VALUES (0, NULL, 'Sin Plan', 0, 0, 'Sin cobertura', FALSE)
    ON CONFLICT (sk_plan) DO NOTHING;

    -- 2. Planes con datos inválidos → stg.rechazos (defensa extra: el OLTP ya tiene CHECK)
    DELETE FROM stg.rechazos WHERE tabla = 'oltp.plan_proteccion';

    INSERT INTO stg.rechazos (tabla, id_origen, motivo)
    SELECT 'oltp.plan_proteccion', p.id_plan::text,
           'Costo negativo o cobertura no positiva'
    FROM oltp.plan_proteccion p
    WHERE p.costo_mensual < 0 OR p.cobertura_maxima <= 0;

    -- 3. Planes válidos (upsert)
    INSERT INTO dw.dim_plan_proteccion
           (id_plan, nombre, costo_mensual, cobertura_maxima, rango_cobertura, tiene_plan)
    SELECT
        p.id_plan,
        TRIM(p.nombre),
        p.costo_mensual,
        p.cobertura_maxima,
        CASE
            WHEN p.cobertura_maxima <= 2500 THEN 'Hasta 2.500'
            WHEN p.cobertura_maxima <= 5000 THEN 'Hasta 5.000'
            ELSE 'Más de 5.000'
        END,
        TRUE
    FROM oltp.plan_proteccion p
    WHERE p.costo_mensual >= 0 AND p.cobertura_maxima > 0
    ON CONFLICT (id_plan) DO UPDATE
       SET nombre           = EXCLUDED.nombre,
           costo_mensual    = EXCLUDED.costo_mensual,
           cobertura_maxima = EXCLUDED.cobertura_maxima,
           rango_cobertura  = EXCLUDED.rango_cobertura;
END;
$$;

-- Ejecutar la carga
CALL stg.cargar_dim_plan_proteccion();

-- Verificación (esperado: 4 filas — 'Sin Plan' con sk_plan = 0 y los 3 planes)
SELECT sk_plan, id_plan, nombre, costo_mensual, cobertura_maxima, rango_cobertura, tiene_plan
FROM dw.dim_plan_proteccion
ORDER BY sk_plan;

-- Evidencia para la documentación: cuántas reservas quedarán como 'Sin Plan'
SELECT COALESCE(d.nombre, 'Sin Plan') AS plan,
       COUNT(*)                       AS reservas,
       ROUND(100.0 * COUNT(*) / SUM(COUNT(*)) OVER (), 1) AS porcentaje
FROM oltp.reserva r
LEFT JOIN dw.dim_plan_proteccion d ON d.id_plan = r.id_plan
GROUP BY COALESCE(d.nombre, 'Sin Plan')
ORDER BY reservas DESC;
