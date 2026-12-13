-- =====================================================================
--  00_setup.sql · Proyecto Neighbor DW
--  PASO PREVIO: crear la base "neighbor" en pgAdmin
--  (clic derecho en Databases → Create → Database → neighbor)
--  y ejecutar ESTE script con el Query Tool abierto sobre "neighbor".
-- =====================================================================

-- Esquemas: oltp = base del primer parcial | stg = limpieza | dw = Data Warehouse
CREATE SCHEMA IF NOT EXISTS oltp;
CREATE SCHEMA IF NOT EXISTS stg;
CREATE SCHEMA IF NOT EXISTS dw;

-- Registros que el ETL descarta durante la limpieza (evidencia para la documentación)
CREATE TABLE IF NOT EXISTS stg.rechazos (
    id_rechazo  BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    tabla       VARCHAR(50)  NOT NULL,          -- tabla de origen, ej: 'oltp.reserva'
    id_origen   VARCHAR(50),                    -- id del registro rechazado
    motivo      VARCHAR(200) NOT NULL,          -- ej: 'cupos superan capacidad'
    fecha       TIMESTAMP    NOT NULL DEFAULT now()
);

-- Verificación: deben aparecer oltp, stg y dw
SELECT schema_name
FROM information_schema.schemata
WHERE schema_name IN ('oltp', 'stg', 'dw');