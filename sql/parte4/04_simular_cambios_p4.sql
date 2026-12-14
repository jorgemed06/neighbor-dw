-- Prueba SCD2: cambia estado_cuenta de un usuario activo y corre el ETL

UPDATE oltp.usuario
SET estado_cuenta = 'suspendida'
WHERE id_usuario = (
    SELECT id_usuario
    FROM oltp.usuario
    WHERE estado_cuenta = 'activa'
    ORDER BY id_usuario
    LIMIT 1
);

CALL stg.sp_etl_dim_usuario();

SELECT
    sk_usuario, id_usuario, nombre_mostrar,
    estado_cuenta, nivel_verificacion,
    fecha_inicio, fecha_fin, es_actual
FROM dw.dim_usuario
WHERE id_usuario IN (
    SELECT id_usuario
    FROM dw.dim_usuario
    GROUP BY id_usuario
    HAVING COUNT(*) > 1
)
ORDER BY id_usuario, fecha_inicio;