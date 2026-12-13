-- =====================================================================
--  sql/parte3/p3_04_fact_ocupacion.sql · Parte 3 (Demanda)
--  ETL de dw.fact_ocupacion
--
--  GRANO: un espacio en un mes (foto del inventario al cierre de cada mes).
--  Tipo: tabla de hechos de "foto periódica" (periodic snapshot). Se recalcula
--  completa en cada ejecución (TRUNCATE + INSERT) porque es pequeña y depende de
--  stg.reserva_limpia.
--
--  DEPENDE DE (deben estar cargadas antes):
--    P1 → dw.dim_tiempo
--    P2 → dw.dim_espacio (SCD2) y dw.dim_ubicacion
--    P3 → stg.reserva_limpia  (p3_03_validacion_reservas.sql)
--
--  Reglas:
--   - Meses: desde el primer mes con reservas hasta el último mes CERRADO antes de
--     la fecha de corte (el mes en curso no tiene foto de cierre todavía).
--   - Un espacio entra al inventario a partir del mes en que su anfitrión se registró
--     (el OLTP no guarda fecha de publicación del espacio).
--   - Espacios 'publicado' o 'pausado': aparecen todos los meses (aunque estén vacíos).
--     Espacios 'eliminado' o 'borrador': solo en los meses en que tuvieron actividad.
--   - sk_espacio = versión de dim_espacio vigente al cierre del mes (SCD2), así la
--     capacidad usada es la que tenía el espacio en ese momento.
--   - sk_tiempo = primer día del mes (AAAAMM01).
--
--  Medidas:
--   capacidad_total      cupos del espacio (versión vigente)
--   cupos_ocupados       suma de cupos de reservas que ocupan el espacio al cierre del mes
--   cupos_libres         capacidad_total - cupos_ocupados (nunca negativo)
--   reservas_activas     reservas que ocupan el espacio al cierre del mes
--   reservas_nuevas      reservas CREADAS en el mes (demanda)
--   reservas_canceladas  reservas CANCELADAS en el mes
--   tasa_ocupacion       cupos_ocupados / capacidad_total   (0 a 1)
-- =====================================================================

CREATE OR REPLACE PROCEDURE stg.cargar_fact_ocupacion()
LANGUAGE plpgsql
AS $$
DECLARE
    v_universo  INT;
    v_cargadas  INT;
BEGIN
    TRUNCATE dw.fact_ocupacion;

    -- Tabla temporal con todas las combinaciones espacio-mes que deben existir
    CREATE TEMP TABLE tmp_ocupacion ON COMMIT DROP AS
    WITH meses AS (
        SELECT m::date                                         AS inicio_mes,
               (m + INTERVAL '1 month - 1 day')::date          AS fin_mes
        FROM generate_series(
                 (SELECT date_trunc('month', MIN(fecha_inicio)) FROM stg.reserva_limpia),
                 date_trunc('month', stg.fecha_corte()) - INTERVAL '1 month',
                 INTERVAL '1 month') AS m
    ),
    espacios AS (
        SELECT e.id_espacio, e.id_ubicacion, e.estado_publicacion,
               date_trunc('month', us.fecha_registro)::date    AS mes_alta
        FROM oltp.espacio e
        JOIN oltp.ubicacion ub ON ub.id_ubicacion = e.id_ubicacion
        JOIN oltp.usuario   us ON us.id_usuario   = ub.id_usuario
    ),
    ocupacion AS (                -- reservas que ocupan el espacio al cierre de cada mes
        SELECT r.id_espacio, m.inicio_mes,
               SUM(r.cantidad_cupos) AS cupos,
               COUNT(*)              AS activas
        FROM stg.reserva_limpia r
        JOIN meses m
          ON r.fecha_inicio <= m.fin_mes
         AND (r.fecha_fin_real IS NULL OR r.fecha_fin_real >= m.fin_mes)
        WHERE r.incluir_en_ocupacion
        GROUP BY r.id_espacio, m.inicio_mes
    ),
    nuevas AS (                   -- demanda: reservas creadas en el mes (sin errores E1/E2/E3)
        SELECT id_espacio, date_trunc('month', fecha_creacion)::date AS inicio_mes, COUNT(*) AS n
        FROM stg.reserva_limpia
        WHERE COALESCE(motivo_exclusion, '') NOT LIKE 'E%'
        GROUP BY 1, 2
    ),
    canceladas AS (
        SELECT id_espacio, date_trunc('month', fecha_cancelacion)::date AS inicio_mes, COUNT(*) AS n
        FROM stg.reserva_limpia
        WHERE estado = 'cancelada'
          AND COALESCE(motivo_exclusion, '') NOT LIKE 'E%'
        GROUP BY 1, 2
    ),
    universo AS (
        -- espacios publicados o pausados: todos los meses desde el alta del anfitrión
        SELECT e.id_espacio, m.inicio_mes, m.fin_mes
        FROM espacios e
        JOIN meses m ON m.inicio_mes >= e.mes_alta
        WHERE e.estado_publicacion IN ('publicado', 'pausado')
        UNION
        -- cualquier espacio (incluso eliminado o borrador) en los meses en que tuvo actividad
        SELECT a.id_espacio, m.inicio_mes, m.fin_mes
        FROM (SELECT id_espacio, inicio_mes FROM ocupacion
              UNION SELECT id_espacio, inicio_mes FROM nuevas
              UNION SELECT id_espacio, inicio_mes FROM canceladas) a
        JOIN meses m ON m.inicio_mes = a.inicio_mes
    )
    SELECT u.id_espacio, e.id_ubicacion, u.inicio_mes, u.fin_mes,
           COALESCE(o.cupos, 0)   AS cupos,
           COALESCE(o.activas, 0) AS activas,
           COALESCE(n.n, 0)       AS nuevas,
           COALESCE(c.n, 0)       AS canceladas
    FROM universo u
    JOIN espacios e        ON e.id_espacio = u.id_espacio
    LEFT JOIN ocupacion o  ON o.id_espacio = u.id_espacio AND o.inicio_mes = u.inicio_mes
    LEFT JOIN nuevas n     ON n.id_espacio = u.id_espacio AND n.inicio_mes = u.inicio_mes
    LEFT JOIN canceladas c ON c.id_espacio = u.id_espacio AND c.inicio_mes = u.inicio_mes;

    SELECT COUNT(*) INTO v_universo FROM tmp_ocupacion;

    -- Carga con búsqueda de claves sustitutas
    INSERT INTO dw.fact_ocupacion (
        sk_tiempo, sk_espacio, sk_ubicacion,
        capacidad_total, cupos_ocupados, cupos_libres,
        reservas_activas, reservas_nuevas, reservas_canceladas, tasa_ocupacion)
    SELECT
        dt.sk_tiempo,
        de.sk_espacio,
        du.sk_ubicacion,
        de.capacidad_total,
        t.cupos,
        GREATEST(de.capacidad_total - t.cupos, 0),
        t.activas,
        t.nuevas,
        t.canceladas,
        ROUND(t.cupos::numeric / de.capacidad_total, 4)
    FROM tmp_ocupacion t
    JOIN dw.dim_tiempo    dt ON dt.fecha = t.inicio_mes
    JOIN dw.dim_espacio   de ON de.id_espacio = t.id_espacio
                            AND t.fin_mes BETWEEN de.fecha_inicio AND de.fecha_fin   -- SCD2
    JOIN dw.dim_ubicacion du ON du.id_ubicacion = t.id_ubicacion;

    GET DIAGNOSTICS v_cargadas = ROW_COUNT;

    IF v_cargadas < v_universo THEN
        RAISE WARNING 'fact_ocupacion: % de % filas no encontraron su dimensión (revisar dim_tiempo, dim_espacio o dim_ubicacion)',
                      v_universo - v_cargadas, v_universo;
    END IF;
    RAISE NOTICE 'fact_ocupacion cargada: % filas', v_cargadas;
END;
$$;

-- Ejecutar la carga
CALL stg.cargar_fact_ocupacion();

-- =====================================================================
--  Verificación y evidencia para la documentación
-- =====================================================================

-- 1. Volumen: filas, meses y espacios
SELECT COUNT(*)                   AS filas,
       COUNT(DISTINCT sk_tiempo)  AS meses,
       COUNT(DISTINCT sk_espacio) AS espacios
FROM dw.fact_ocupacion;

-- 2. Integridad: ningún cupo libre negativo ni tasa mayor a 1 (esperado: 0 y 0)
SELECT COUNT(*) FILTER (WHERE cupos_libres < 0)   AS cupos_negativos,
       COUNT(*) FILTER (WHERE tasa_ocupacion > 1) AS tasas_mayores_a_1
FROM dw.fact_ocupacion;

-- 3. Cuadre con el staging: las reservas nuevas del hecho = reservas válidas de stg
--    creadas dentro del rango de meses (esperado: diferencia 0)
SELECT (SELECT SUM(reservas_nuevas) FROM dw.fact_ocupacion) AS nuevas_en_hecho,
       (SELECT COUNT(*) FROM stg.reserva_limpia
        WHERE COALESCE(motivo_exclusion, '') NOT LIKE 'E%'
          AND fecha_creacion < date_trunc('month', stg.fecha_corte())) AS nuevas_en_stg;

-- 4. Tasa de ocupación por año
SELECT t.anio,
       SUM(f.cupos_ocupados)                                         AS cupos_ocupados,
       SUM(f.capacidad_total)                                        AS capacidad,
       ROUND(100.0 * SUM(f.cupos_ocupados) / SUM(f.capacidad_total), 1) AS tasa_ocupacion_pct
FROM dw.fact_ocupacion f
JOIN dw.dim_tiempo t ON t.sk_tiempo = f.sk_tiempo
GROUP BY t.anio
ORDER BY t.anio;
