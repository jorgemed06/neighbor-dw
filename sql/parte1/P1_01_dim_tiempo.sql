-- =====================================================================
--  sql/parte1/P1_01_dim_tiempo.sql · Parte 1 (Finanzas)
--  Llena dw.dim_tiempo: el calendario del Data Warehouse.
--
--  Qué es:   una fila por cada día, del 2022-01-01 al 2027-12-31.
--  Grano:    un día.
--  Jerarquía: año → semestre → trimestre → mes → día.
--  Por qué:  todas las tablas de hechos (pagos, ocupación, reseñas) se
--            conectan aquí con sk_tiempo, y así se puede agrupar por mes,
--            trimestre o año sin calcular fechas en cada consulta.
--  Origen:   no viene del OLTP; se genera con generate_series.
--  Clave:    sk_tiempo = AAAAMMDD (ej: 20260315), legible y ordenable.
--
--  La carga está dentro del procedimiento stg.cargar_dim_tiempo() para que
--  etl_run.sql la pueda llamar con CALL. Se puede ejecutar varias veces.
-- =====================================================================

CREATE OR REPLACE PROCEDURE stg.cargar_dim_tiempo()
LANGUAGE plpgsql
AS $$
BEGIN
    INSERT INTO dw.dim_tiempo (
        sk_tiempo, fecha, dia, dia_semana, nombre_dia, es_fin_semana,
        semana_anio, mes, nombre_mes, anio_mes, trimestre, semestre, anio
    )
    SELECT
        TO_CHAR(d, 'YYYYMMDD')::INT                         AS sk_tiempo,
        d                                                   AS fecha,
        EXTRACT(DAY     FROM d)::SMALLINT                   AS dia,
        EXTRACT(ISODOW  FROM d)::SMALLINT                   AS dia_semana,     -- 1 = lunes … 7 = domingo
        (ARRAY['Lunes','Martes','Miércoles','Jueves','Viernes','Sábado','Domingo'])
            [EXTRACT(ISODOW FROM d)::INT]                        AS nombre_dia,
        EXTRACT(ISODOW  FROM d) IN (6, 7)                   AS es_fin_semana,
        EXTRACT(WEEK    FROM d)::SMALLINT                   AS semana_anio,
        EXTRACT(MONTH   FROM d)::SMALLINT                   AS mes,
        (ARRAY['Enero','Febrero','Marzo','Abril','Mayo','Junio','Julio',
               'Agosto','Septiembre','Octubre','Noviembre','Diciembre'])
            [EXTRACT(MONTH FROM d)::INT]                         AS nombre_mes,
        TO_CHAR(d, 'YYYY-MM')                               AS anio_mes,
        EXTRACT(QUARTER FROM d)::SMALLINT                   AS trimestre,
        CASE WHEN EXTRACT(MONTH FROM d) <= 6 THEN 1 ELSE 2 END AS semestre,
        EXTRACT(YEAR    FROM d)::SMALLINT                   AS anio
    FROM generate_series(DATE '2022-01-01', DATE '2027-12-31', INTERVAL '1 day') AS g(dia_ts)
    CROSS JOIN LATERAL (SELECT g.dia_ts::DATE AS d) x
    ON CONFLICT (sk_tiempo) DO NOTHING;
END;
$$;

-- Ejecutar la carga
CALL stg.cargar_dim_tiempo();

-- Verificación: deben salir 2191 días, del 2022-01-01 al 2027-12-31
SELECT COUNT(*) AS dias, MIN(fecha) AS desde, MAX(fecha) AS hasta
FROM dw.dim_tiempo;

-- Muestra de la jerarquía
SELECT anio, semestre, trimestre, mes, nombre_mes, COUNT(*) AS dias
FROM dw.dim_tiempo
WHERE anio = 2026
GROUP BY anio, semestre, trimestre, mes, nombre_mes
ORDER BY mes;
