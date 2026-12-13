-- =====================================================================
--  sql/parte3/p3_03_validacion_reservas.sql · Parte 3 (Demanda)
--  Limpieza y validación de oltp.reserva  →  stg.reserva_limpia
--
--  stg.reserva_limpia tiene TODAS las reservas (ninguna se borra), con:
--    - fecha_fin_real: cuándo dejó de ocupar el espacio (el OLTP no la guarda)
--    - incluir_en_ocupacion: si cuenta o no para fact_ocupacion
--    - motivo_exclusion: por qué no cuenta
--
--  La usan:
--    - Parte 3 → fact_ocupacion (solo filas con incluir_en_ocupacion = TRUE)
--    - Parte 1 → fact_pagos toma de aquí cantidad_cupos y precio_mensual_acordado
--                (TODAS las filas: el dinero cobrado es real aunque la reserva tenga errores)
--
--  Reglas de fecha_fin_real:
--    activa     → NULL (sigue ocupando)
--    finalizada → último periodo_fin de sus pagos
--    cancelada  → la menor entre fecha_cancelacion y el último periodo_fin pagado
--    pendiente  → no ocupa (todavía no empieza)
--
--  Regla de ocupación (foto al cierre de cada mes):
--    una reserva ocupa el mes M si  fecha_inicio <= último día de M
--                                AND (fecha_fin_real IS NULL OR fecha_fin_real >= último día de M)
--
--  Errores que se envían a stg.rechazos:
--    E1. fecha_cancelacion anterior a fecha_creacion (fecha imposible)
--    E2. reserva finalizada sin ningún pago
--    E3. sobrecupo (RI-03): en algún mes la suma de cupos supera la capacidad
--        → se rechaza la reserva creada después (orden de llegada por fecha_creacion)
--
--  Se puede ejecutar varias veces.
-- =====================================================================

-- 1. Tabla de staging ------------------------------------------------------
DROP TABLE IF EXISTS stg.reserva_limpia;
CREATE TABLE stg.reserva_limpia (
    id_reserva               BIGINT PRIMARY KEY,
    id_usuario               INT           NOT NULL,
    id_espacio               INT           NOT NULL,
    id_categoria             SMALLINT      NOT NULL,
    id_plan                  SMALLINT,                   -- NULL = Sin Plan (en el DW → sk_plan 0)
    fecha_creacion           TIMESTAMP     NOT NULL,
    fecha_inicio             DATE          NOT NULL,
    fecha_cancelacion        DATE,
    fecha_fin_real           DATE,
    cantidad_cupos           SMALLINT      NOT NULL,
    precio_mensual_acordado  NUMERIC(10,2) NOT NULL,
    estado                   VARCHAR(15)   NOT NULL,
    descripcion_contenido    VARCHAR(300)  NOT NULL,
    incluir_en_ocupacion     BOOLEAN       NOT NULL,
    motivo_exclusion         VARCHAR(100)
);

-- Fecha de corte de los datos: el último cobro registrado.
-- (No se usa CURRENT_DATE para que el resultado no cambie según el día en que se ejecute.)
CREATE OR REPLACE FUNCTION stg.fecha_corte()
RETURNS DATE
LANGUAGE sql STABLE
AS $$ SELECT MAX(fecha_cobro)::date FROM oltp.pago $$;

-- 2. Procedimiento de validación ------------------------------------------
CREATE OR REPLACE PROCEDURE stg.validar_reservas()
LANGUAGE plpgsql
AS $$
DECLARE
    v_e1 INT; v_e2 INT; v_e3 INT;
BEGIN
    TRUNCATE stg.reserva_limpia;
    DELETE FROM stg.rechazos WHERE tabla = 'oltp.reserva';

    -- 2.1 Copia limpia + cálculo de fecha_fin_real
    INSERT INTO stg.reserva_limpia
    SELECT
        r.id_reserva, r.id_usuario, r.id_espacio, r.id_categoria, r.id_plan,
        r.fecha_creacion, r.fecha_inicio, r.fecha_cancelacion,
        CASE LOWER(TRIM(r.estado))
            WHEN 'activa'     THEN NULL
            WHEN 'finalizada' THEN p.ultimo_periodo_fin
            WHEN 'cancelada'  THEN LEAST(r.fecha_cancelacion, p.ultimo_periodo_fin)
            ELSE NULL
        END                                         AS fecha_fin_real,
        r.cantidad_cupos,
        r.precio_mensual_acordado,
        LOWER(TRIM(r.estado))                       AS estado,
        TRIM(r.descripcion_contenido),
        TRUE                                        AS incluir_en_ocupacion,
        NULL                                        AS motivo_exclusion
    FROM oltp.reserva r
    LEFT JOIN (
        SELECT id_reserva, MAX(periodo_fin) AS ultimo_periodo_fin
        FROM oltp.pago
        GROUP BY id_reserva
    ) p ON p.id_reserva = r.id_reserva;

    -- 2.2 Exclusiones normales (no son errores, solo no ocupan espacio)
    UPDATE stg.reserva_limpia
       SET incluir_en_ocupacion = FALSE, motivo_exclusion = 'Pendiente: aún no inicia'
     WHERE estado = 'pendiente';

    UPDATE stg.reserva_limpia
       SET incluir_en_ocupacion = FALSE, motivo_exclusion = 'Cancelada antes de iniciar'
     WHERE estado = 'cancelada'
       AND (fecha_fin_real IS NULL OR fecha_fin_real < fecha_inicio)
       AND fecha_cancelacion >= fecha_creacion::date;

    -- 2.3 E1: fecha de cancelación anterior a la creación (imposible)
    UPDATE stg.reserva_limpia
       SET incluir_en_ocupacion = FALSE,
           motivo_exclusion     = 'E1: fecha_cancelacion anterior a fecha_creacion'
     WHERE fecha_cancelacion < fecha_creacion::date;
    GET DIAGNOSTICS v_e1 = ROW_COUNT;

    -- 2.4 E2: reserva finalizada sin pagos (no se puede saber cuándo terminó)
    UPDATE stg.reserva_limpia
       SET incluir_en_ocupacion = FALSE,
           motivo_exclusion     = 'E2: finalizada sin pagos'
     WHERE estado = 'finalizada' AND fecha_fin_real IS NULL;
    GET DIAGNOSTICS v_e2 = ROW_COUNT;

    -- 2.5 E3: sobrecupo (RI-03). Se acumulan los cupos de cada espacio en cada cierre
    --     de mes, por orden de llegada; la reserva que hace pasar la capacidad se rechaza.
    WITH meses AS (
        SELECT (date_trunc('month', m) + INTERVAL '1 month - 1 day')::date AS fin_mes
        FROM generate_series(
                 (SELECT date_trunc('month', MIN(fecha_inicio)) FROM stg.reserva_limpia),
                 date_trunc('month', stg.fecha_corte()) - INTERVAL '1 month',
                 INTERVAL '1 month') AS m
    ),
    ocupacion AS (
        SELECT r.id_reserva, r.id_espacio, r.cantidad_cupos, r.fecha_creacion, m.fin_mes,
               e.capacidad_total,
               SUM(r.cantidad_cupos) OVER (
                   PARTITION BY r.id_espacio, m.fin_mes
                   ORDER BY r.fecha_creacion, r.id_reserva
               ) AS cupos_acumulados
        FROM stg.reserva_limpia r
        JOIN meses m
          ON r.fecha_inicio <= m.fin_mes
         AND (r.fecha_fin_real IS NULL OR r.fecha_fin_real >= m.fin_mes)
        JOIN oltp.espacio e ON e.id_espacio = r.id_espacio
        WHERE r.incluir_en_ocupacion
    )
    UPDATE stg.reserva_limpia rl
       SET incluir_en_ocupacion = FALSE,
           motivo_exclusion     = 'E3: sobrecupo (supera capacidad del espacio)'
     WHERE rl.id_reserva IN (SELECT id_reserva FROM ocupacion
                             WHERE cupos_acumulados > capacidad_total);
    GET DIAGNOSTICS v_e3 = ROW_COUNT;

    -- 2.6 Registrar errores en stg.rechazos
    INSERT INTO stg.rechazos (tabla, id_origen, motivo)
    SELECT 'oltp.reserva', id_reserva::text, motivo_exclusion
    FROM stg.reserva_limpia
    WHERE motivo_exclusion LIKE 'E%';

    RAISE NOTICE 'Reservas validadas. E1 (fecha imposible): %, E2 (finalizada sin pagos): %, E3 (sobrecupo): %',
                 v_e1, v_e2, v_e3;
END;
$$;

-- 3. Ejecutar --------------------------------------------------------------
CALL stg.validar_reservas();

-- 4. Verificación y evidencia para la documentación -----------------------
-- 4.1 Resumen: cuántas reservas cuentan para ocupación y por qué se excluyen las demás
SELECT COALESCE(motivo_exclusion, 'Incluida en ocupación') AS resultado,
       COUNT(*) AS reservas
FROM stg.reserva_limpia
GROUP BY 1
ORDER BY reservas DESC;

-- 4.2 Errores enviados a stg.rechazos
SELECT motivo, COUNT(*) AS cantidad
FROM stg.rechazos
WHERE tabla = 'oltp.reserva'
GROUP BY motivo;

-- 4.3 Comprobación: después de la limpieza ya no hay ningún mes con sobrecupo (esperado: 0)
WITH meses AS (
    SELECT (date_trunc('month', m) + INTERVAL '1 month - 1 day')::date AS fin_mes
    FROM generate_series('2023-01-01'::date,
                         date_trunc('month', stg.fecha_corte()) - INTERVAL '1 month',
                         INTERVAL '1 month') AS m
)
SELECT COUNT(*) AS meses_con_sobrecupo
FROM (
    SELECT r.id_espacio, m.fin_mes
    FROM stg.reserva_limpia r
    JOIN meses m ON r.fecha_inicio <= m.fin_mes
                AND (r.fecha_fin_real IS NULL OR r.fecha_fin_real >= m.fin_mes)
    JOIN oltp.espacio e ON e.id_espacio = r.id_espacio
    WHERE r.incluir_en_ocupacion
    GROUP BY r.id_espacio, m.fin_mes, e.capacidad_total
    HAVING SUM(r.cantidad_cupos) > e.capacidad_total
) x;
