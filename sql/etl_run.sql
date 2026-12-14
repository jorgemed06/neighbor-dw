-- =====================================================================
--  sql/etl_run.sql · Proyecto Neighbor DW · SCRIPT MAESTRO DEL ETL   [P1]
--
--  Corre todos los procedimientos ETL del grupo en el orden correcto:
--  primero las dimensiones, después la limpieza de reservas, después las
--  tablas de hechos y al final los KPIs.
--
--  Requisito: haber ejecutado UNA vez los scripts de cada parte
--  (sql/parte1 … sql/parte4), que son los que CREAN los procedimientos.
--  Desde ahí, para recargar todo el DW basta con correr este archivo.
--
--  Orden y por qué:
--   1. Dimensiones sin dependencias (tiempo, método de pago, ubicación,
--      espacio, categoría, plan, usuario).
--   2. Limpieza de reservas (P3): la necesitan fact_ocupacion y fact_pagos.
--   3. Tablas de hechos: buscan las sk_ en las dimensiones ya cargadas.
--   4. KPIs de la Parte 3 (vistas materializadas que leen fact_pagos).
-- =====================================================================

-- 1. DIMENSIONES ---------------------------------------------------------
CALL stg.cargar_dim_tiempo();            -- P1
CALL stg.cargar_dim_metodo_pago();       -- P1
CALL stg.cargar_dim_ubicacion();         -- P2
CALL stg.cargar_dim_espacio();           -- P2 (SCD2)
CALL stg.cargar_dim_categoria_uso();     -- P3
CALL stg.cargar_dim_plan_proteccion();   -- P3
CALL stg.sp_etl_dim_usuario();           -- P4 (SCD2)

-- 2. LIMPIEZA COMPARTIDA ---------------------------------------------------
CALL stg.validar_reservas();             -- P3 → stg.reserva_limpia

-- 3. TABLAS DE HECHOS ------------------------------------------------------
CALL stg.cargar_fact_ocupacion();        -- P3
CALL stg.cargar_fact_pagos();            -- P1
CALL stg.sp_etl_fact_resenas();          -- P4

-- 4. KPIs ----------------------------------------------------------------
CALL stg.refrescar_kpis_p3();            -- P3 (vistas materializadas)

ANALYZE;

-- 5. RESUMEN DE LA CARGA ---------------------------------------------------
SELECT 'P1' AS parte, 'dw.dim_tiempo' AS tabla, COUNT(*) AS filas FROM dw.dim_tiempo
UNION ALL SELECT 'P1', 'dw.dim_metodo_pago',     COUNT(*) FROM dw.dim_metodo_pago
UNION ALL SELECT 'P1', 'dw.fact_pagos',          COUNT(*) FROM dw.fact_pagos
UNION ALL SELECT 'P2', 'dw.dim_ubicacion',       COUNT(*) FROM dw.dim_ubicacion
UNION ALL SELECT 'P2', 'dw.dim_espacio',         COUNT(*) FROM dw.dim_espacio
UNION ALL SELECT 'P3', 'dw.dim_categoria_uso',   COUNT(*) FROM dw.dim_categoria_uso
UNION ALL SELECT 'P3', 'dw.dim_plan_proteccion', COUNT(*) FROM dw.dim_plan_proteccion
UNION ALL SELECT 'P3', 'dw.fact_ocupacion',      COUNT(*) FROM dw.fact_ocupacion
UNION ALL SELECT 'P4', 'dw.dim_usuario',         COUNT(*) FROM dw.dim_usuario
UNION ALL SELECT 'P4', 'dw.fact_resenas',        COUNT(*) FROM dw.fact_resenas
UNION ALL SELECT 'STG', 'stg.rechazos',          COUNT(*) FROM stg.rechazos;
