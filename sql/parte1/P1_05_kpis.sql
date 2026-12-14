-- =====================================================================
--  sql/parte1/P1_05_kpis.sql · Parte 1 (Finanzas)
--  Vistas de KPIs financieros (las usa la pantalla Finanzas de la app)
--
--  Reglas de negocio:
--   - Cobrado bruto  = pagos exitosos + reembolsados (ambos se le cobraron al cliente)
--   - Reembolsos     = pagos reembolsados → SE RESTAN de los ingresos
--   - Ingreso neto   = cobrado bruto − reembolsos
--   - Comisión Neighbor = comisión de los pagos exitosos (en un reembolso se devuelve)
--   - Pagado a anfitriones = monto_liquidado (solo liquidaciones 'pagada')
--   - Los pagos fallidos no suman dinero: solo cuentan para la tasa de fallos
-- =====================================================================

-- 1. Vista base: cada pago con sus atributos de dimensiones ya unidos.
--    La app filtra sobre esta vista (fechas, región, ciudad, método).
CREATE OR REPLACE VIEW dw.v_p1_pagos AS
SELECT
    f.id_pago,
    t.fecha,
    t.anio,
    t.trimestre,
    t.anio_mes,
    u.region,
    u.ciudad,
    m.tipo        AS tipo_metodo,
    m.marca       AS metodo,
    f.estado_pago,
    f.estado_liquidacion,
    f.monto_total,
    f.comision_plataforma,
    f.monto_anfitrion,
    f.monto_liquidado
FROM dw.fact_pagos f
JOIN dw.dim_tiempo      t ON t.sk_tiempo    = f.sk_tiempo
JOIN dw.dim_ubicacion   u ON u.sk_ubicacion = f.sk_ubicacion
JOIN dw.dim_metodo_pago m ON m.sk_metodo    = f.sk_metodo;

-- 2. KPIs por mes: ingresos, reembolsos, comisión, pagos a anfitriones y tasa de fallidos
CREATE OR REPLACE VIEW dw.v_p1_kpi_mensual AS
SELECT
    anio_mes,
    SUM(monto_total) FILTER (WHERE estado_pago IN ('exitoso','reembolsado'))           AS cobrado_bruto,
    SUM(monto_total) FILTER (WHERE estado_pago = 'reembolsado')                        AS reembolsos,
    COALESCE(SUM(monto_total) FILTER (WHERE estado_pago IN ('exitoso','reembolsado')), 0)
      - COALESCE(SUM(monto_total) FILTER (WHERE estado_pago = 'reembolsado'), 0)       AS ingreso_neto,
    SUM(comision_plataforma) FILTER (WHERE estado_pago = 'exitoso')                    AS comision_neighbor,
    SUM(monto_liquidado)                                                               AS pagado_anfitriones,
    COUNT(*)                                                                           AS intentos_cobro,
    COUNT(*) FILTER (WHERE estado_pago = 'fallido')                                    AS cobros_fallidos,
    ROUND(100.0 * COUNT(*) FILTER (WHERE estado_pago = 'fallido') / COUNT(*), 2)       AS tasa_fallidos_pct
FROM dw.v_p1_pagos
GROUP BY anio_mes
ORDER BY anio_mes;

-- 3. Liquidaciones a anfitriones: pendientes vs pagadas vs fallidas
CREATE OR REPLACE VIEW dw.v_p1_liquidaciones AS
SELECT
    estado_liquidacion,
    COUNT(*)              AS pagos,
    SUM(monto_anfitrion)  AS monto_para_anfitrion,
    SUM(monto_liquidado)  AS monto_ya_pagado
FROM dw.fact_pagos
WHERE estado_pago = 'exitoso'
GROUP BY estado_liquidacion;

-- 4. Ingresos por método de pago
CREATE OR REPLACE VIEW dw.v_p1_por_metodo AS
SELECT
    metodo,
    COUNT(*) FILTER (WHERE estado_pago = 'exitoso')                          AS cobros_exitosos,
    SUM(monto_total) FILTER (WHERE estado_pago = 'exitoso')                  AS ingreso_neto,
    ROUND(100.0 * COUNT(*) FILTER (WHERE estado_pago = 'fallido') / COUNT(*), 2) AS tasa_fallidos_pct
FROM dw.v_p1_pagos
GROUP BY metodo
ORDER BY ingreso_neto DESC;

-- ---------------------------------------------------------------------
-- Consultas de prueba (capturas para la documentación)
-- ---------------------------------------------------------------------

-- Totales generales
SELECT
    SUM(cobrado_bruto)       AS cobrado_bruto,
    SUM(reembolsos)          AS reembolsos,
    SUM(ingreso_neto)        AS ingreso_neto,
    SUM(comision_neighbor)   AS comision_neighbor,
    SUM(pagado_anfitriones)  AS pagado_anfitriones,
    ROUND(100.0 * SUM(cobros_fallidos) / SUM(intentos_cobro), 2) AS tasa_fallidos_pct
FROM dw.v_p1_kpi_mensual;

-- Últimos 12 meses
SELECT * FROM dw.v_p1_kpi_mensual ORDER BY anio_mes DESC LIMIT 12;

SELECT * FROM dw.v_p1_liquidaciones;

SELECT * FROM dw.v_p1_por_metodo;
