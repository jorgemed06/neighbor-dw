-- =====================================================================
--  sql/parte1/P1_02_dim_metodo_pago.sql · Parte 1 (Finanzas)
--  Llena dw.dim_metodo_pago desde oltp.metodo_pago.
--
--  Qué es:   una fila por cada método de pago registrado (tarjeta o cuenta).
--  Grano:    un método de pago.
--  Jerarquía: tipo → marca  (ej: tarjeta → Visa).
--  Limpieza:
--    - Las cuentas bancarias no tienen marca (NULL) → 'Cuenta bancaria'.
--    - Se estandariza el texto (sin espacios sobrantes).
--  Seguridad: NO se copian token_pasarela ni ultimos_cuatro. El DW es para
--             analizar, no necesita datos sensibles (coherente con el
--             esquema de seguridad del primer parcial).
--
--  La carga está dentro del procedimiento stg.cargar_dim_metodo_pago() para que
--  etl_run.sql la pueda llamar con CALL.
--  Se puede ejecutar varias veces: si el método ya existe, lo actualiza (SCD tipo 1).
-- =====================================================================

CREATE OR REPLACE PROCEDURE stg.cargar_dim_metodo_pago()
LANGUAGE plpgsql
AS $$
BEGIN
    INSERT INTO dw.dim_metodo_pago (id_metodo, tipo, marca, descripcion)
    SELECT
        m.id_metodo,
        LOWER(TRIM(m.tipo))                                         AS tipo,
        COALESCE(NULLIF(TRIM(m.marca), ''), 'Cuenta bancaria')      AS marca,
        CASE
            WHEN LOWER(TRIM(m.tipo)) = 'tarjeta'
                THEN 'Tarjeta ' || COALESCE(NULLIF(TRIM(m.marca), ''), 'sin marca')
            ELSE 'Cuenta bancaria'
        END                                                         AS descripcion
    FROM oltp.metodo_pago m
    ON CONFLICT (id_metodo) DO UPDATE
    SET tipo        = EXCLUDED.tipo,
        marca       = EXCLUDED.marca,
        descripcion = EXCLUDED.descripcion;
END;
$$;

-- Ejecutar la carga
CALL stg.cargar_dim_metodo_pago();

-- Verificación: cuántos métodos hay de cada tipo y marca
SELECT tipo, marca, descripcion, COUNT(*) AS cantidad
FROM dw.dim_metodo_pago
GROUP BY tipo, marca, descripcion
ORDER BY cantidad DESC;
