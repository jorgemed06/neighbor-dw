-- =====================================================================
--  sql/parte1/P1_03_fact_pagos.sql · Parte 1 (Finanzas)
--  ETL de dw.fact_pagos · GRANO: un intento de cobro (una fila por pago válido)
--
--  Pasos del procedimiento stg.cargar_fact_pagos():
--   1. LIMPIEZA → stg.pago_limpio (todos los pagos del OLTP, con su veredicto)
--        - moneda: UPPER(TRIM())  ('usd' → 'USD')
--        - pago duplicado: mismo cobro exitoso (reserva, periodo, monto)
--          repetido segundos después → se rechaza la copia, queda el primero
--        - comisión mayor que el monto → rechazo (RI-05)
--        - pagos fallidos y reembolsados NO se borran: quedan marcados en
--          estado_pago (los KPIs los filtran o los restan)
--   2. BÚSQUEDA DE CLAVES (sk_) en las dimensiones
--        - dim_tiempo por fecha de cobro (sk = AAAAMMDD)
--        - SCD2 (espacio, arrendatario, anfitrión): la versión vigente en la
--          fecha del cobro → fecha_cobro BETWEEN fecha_inicio AND fecha_fin
--        - plan nulo → sk_plan 0 'Sin Plan' (definido por la Parte 3)
--        - anfitrión: RESERVA → ESPACIO → UBICACION.id_usuario
--        - LIQUIDACION con LEFT JOIN: los fallidos/reembolsados no tienen
--          → estado_liquidacion 'sin_liquidacion', monto_liquidado 0
--   3. CARGA en dw.fact_pagos (se vacía y se recarga: re-ejecutable)
--      Los pagos que no encuentran alguna dimensión van a stg.rechazos.
--
--  Depende de: P1 (dim_tiempo, dim_metodo_pago), P2 (dim_ubicacion, dim_espacio),
--              P3 (dim_categoria_uso, dim_plan_proteccion, stg.reserva_limpia),
--              P4 (dim_usuario).
-- =====================================================================

CREATE OR REPLACE PROCEDURE stg.cargar_fact_pagos()
LANGUAGE plpgsql
AS $$
BEGIN
    -- -----------------------------------------------------------------
    -- 1. LIMPIEZA: stg.pago_limpio
    -- -----------------------------------------------------------------
    DROP TABLE IF EXISTS stg.pago_limpio;

    CREATE TABLE stg.pago_limpio AS
    WITH base AS (
        SELECT
            p.id_pago,
            p.id_reserva,
            p.id_metodo,
            p.fecha_cobro,
            p.periodo_inicio,
            p.periodo_fin,
            p.monto_total,
            p.comision_plataforma,
            LOWER(TRIM(p.estado_pago))  AS estado_pago,
            UPPER(TRIM(p.moneda))       AS moneda,
            -- Primer cobro exitoso del mismo periodo de la misma reserva con el mismo monto
            FIRST_VALUE(p.fecha_cobro) OVER w AS primer_cobro_igual,
            ROW_NUMBER()               OVER w AS n_cobro_igual
        FROM oltp.pago p
        WINDOW w AS (PARTITION BY p.id_reserva, p.periodo_inicio, p.monto_total, LOWER(TRIM(p.estado_pago))
                     ORDER BY p.fecha_cobro, p.id_pago)
    )
    SELECT
        b.*,
        CASE
            WHEN b.comision_plataforma > b.monto_total
                THEN 'Comisión mayor que el monto (RI-05)'
            WHEN b.estado_pago = 'exitoso'
             AND b.n_cobro_igual > 1
             AND b.fecha_cobro - b.primer_cobro_igual <= INTERVAL '5 minutes'
                THEN 'Pago duplicado (mismo cobro repetido segundos después)'
            ELSE NULL
        END AS motivo_rechazo
    FROM base b;

    -- Rechazos de limpieza (se borran los de una corrida anterior)
    DELETE FROM stg.rechazos WHERE tabla = 'oltp.pago';

    INSERT INTO stg.rechazos (tabla, id_origen, motivo)
    SELECT 'oltp.pago', id_pago::text, motivo_rechazo
    FROM stg.pago_limpio
    WHERE motivo_rechazo IS NOT NULL;

    -- -----------------------------------------------------------------
    -- 2 y 3. BÚSQUEDA DE CLAVES y CARGA
    -- -----------------------------------------------------------------
    TRUNCATE TABLE dw.fact_pagos;

    DROP TABLE IF EXISTS stg.pago_con_claves;

    CREATE TABLE stg.pago_con_claves AS
    SELECT
        p.id_pago,
        dt.sk_tiempo,
        dm.sk_metodo,
        de.sk_espacio,
        du.sk_ubicacion,
        dc.sk_categoria,
        COALESCE(dp.sk_plan, 0)                          AS sk_plan,       -- 0 = Sin Plan
        da.sk_usuario                                    AS sk_arrendatario,
        dh.sk_usuario                                    AS sk_anfitrion,
        p.id_reserva,
        p.estado_pago,
        COALESCE(l.estado, 'sin_liquidacion')            AS estado_liquidacion,
        p.monto_total,
        p.comision_plataforma,
        p.monto_total - p.comision_plataforma            AS monto_anfitrion,
        CASE WHEN l.estado = 'pagada' THEN l.monto ELSE 0 END AS monto_liquidado,
        r.cantidad_cupos,
        r.precio_mensual_acordado,
        COALESCE(l.es_garantizada, FALSE)                AS es_garantizada
    FROM stg.pago_limpio p
    JOIN stg.reserva_limpia r          ON r.id_reserva   = p.id_reserva
    JOIN oltp.espacio e                ON e.id_espacio   = r.id_espacio
    JOIN oltp.ubicacion u              ON u.id_ubicacion = e.id_ubicacion
    LEFT JOIN oltp.liquidacion l       ON l.id_pago      = p.id_pago
    LEFT JOIN dw.dim_tiempo dt         ON dt.fecha       = p.fecha_cobro::date
    LEFT JOIN dw.dim_metodo_pago dm    ON dm.id_metodo   = p.id_metodo
    LEFT JOIN dw.dim_ubicacion du      ON du.id_ubicacion = u.id_ubicacion
    LEFT JOIN dw.dim_categoria_uso dc  ON dc.id_categoria = r.id_categoria
    LEFT JOIN dw.dim_plan_proteccion dp ON dp.id_plan    = r.id_plan
    LEFT JOIN dw.dim_espacio de        ON de.id_espacio  = e.id_espacio
                                      AND p.fecha_cobro::date BETWEEN de.fecha_inicio AND de.fecha_fin
    LEFT JOIN dw.dim_arrendatario da   ON da.id_usuario  = r.id_usuario
                                      AND p.fecha_cobro::date BETWEEN da.fecha_inicio AND da.fecha_fin
    LEFT JOIN dw.dim_anfitrion dh      ON dh.id_usuario  = u.id_usuario
                                      AND p.fecha_cobro::date BETWEEN dh.fecha_inicio AND dh.fecha_fin
    WHERE p.motivo_rechazo IS NULL;

    -- Pagos que no encontraron alguna dimensión → rechazos (para que no se pierdan en silencio)
    INSERT INTO stg.rechazos (tabla, id_origen, motivo)
    SELECT 'oltp.pago', id_pago::text,
           'Sin clave en: ' || CONCAT_WS(', ',
               CASE WHEN sk_tiempo       IS NULL THEN 'dim_tiempo' END,
               CASE WHEN sk_metodo       IS NULL THEN 'dim_metodo_pago' END,
               CASE WHEN sk_espacio      IS NULL THEN 'dim_espacio' END,
               CASE WHEN sk_ubicacion    IS NULL THEN 'dim_ubicacion' END,
               CASE WHEN sk_categoria    IS NULL THEN 'dim_categoria_uso' END,
               CASE WHEN sk_arrendatario IS NULL THEN 'dim_usuario (arrendatario)' END,
               CASE WHEN sk_anfitrion    IS NULL THEN 'dim_usuario (anfitrión)' END)
    FROM stg.pago_con_claves
    WHERE sk_tiempo IS NULL OR sk_metodo IS NULL OR sk_espacio IS NULL OR sk_ubicacion IS NULL
       OR sk_categoria IS NULL OR sk_arrendatario IS NULL OR sk_anfitrion IS NULL;

    INSERT INTO dw.fact_pagos (
        id_pago, sk_tiempo, sk_metodo, sk_espacio, sk_ubicacion, sk_categoria, sk_plan,
        sk_arrendatario, sk_anfitrion, id_reserva, estado_pago, estado_liquidacion,
        monto_total, comision_plataforma, monto_anfitrion, monto_liquidado,
        cantidad_cupos, precio_mensual_acordado, es_garantizada
    )
    SELECT
        id_pago, sk_tiempo, sk_metodo, sk_espacio, sk_ubicacion, sk_categoria, sk_plan,
        sk_arrendatario, sk_anfitrion, id_reserva, estado_pago, estado_liquidacion,
        monto_total, comision_plataforma, monto_anfitrion, monto_liquidado,
        cantidad_cupos, precio_mensual_acordado, es_garantizada
    FROM stg.pago_con_claves
    WHERE sk_tiempo IS NOT NULL AND sk_metodo IS NOT NULL AND sk_espacio IS NOT NULL
      AND sk_ubicacion IS NOT NULL AND sk_categoria IS NOT NULL
      AND sk_arrendatario IS NOT NULL AND sk_anfitrion IS NOT NULL
    ORDER BY sk_tiempo, id_pago;   -- se guarda ordenado por fecha: así el índice BRIN de sk_tiempo funciona bien
END;
$$;

-- Ejecutar la carga
CALL stg.cargar_fact_pagos();

-- Verificación 1: cuadre OLTP → DW (todo pago está en el hecho o en rechazos)
SELECT
    (SELECT COUNT(*) FROM oltp.pago)                                  AS pagos_oltp,
    (SELECT COUNT(*) FROM dw.fact_pagos)                              AS pagos_dw,
    (SELECT COUNT(*) FROM stg.rechazos WHERE tabla = 'oltp.pago')     AS pagos_rechazados,
    (SELECT COUNT(*) FROM oltp.pago)
      - (SELECT COUNT(*) FROM dw.fact_pagos)
      - (SELECT COUNT(*) FROM stg.rechazos WHERE tabla = 'oltp.pago') AS diferencia;   -- esperado: 0

-- Verificación 2: motivos de rechazo
SELECT motivo, COUNT(*) AS cantidad
FROM stg.rechazos
WHERE tabla = 'oltp.pago'
GROUP BY motivo
ORDER BY cantidad DESC;

-- Verificación 3: pagos por estado
SELECT estado_pago, estado_liquidacion, COUNT(*) AS pagos, SUM(monto_total) AS monto
FROM dw.fact_pagos
GROUP BY estado_pago, estado_liquidacion
ORDER BY estado_pago, estado_liquidacion;
