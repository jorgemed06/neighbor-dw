-- =====================================================================
--  sql/parte4/02_etl_dim_usuario.sql · Parte 4 (Usuarios y reputación)
--  ETL de dw.dim_usuario (SCD tipo 2 sobre estado_cuenta y nivel_verificacion)
--
--  Correcciones (revisión del 13/12):
--   1. stg.rechazos se llena con sus columnas reales: (tabla, id_origen, motivo).
--   2. Los correos duplicados se REGISTRAN en stg.rechazos como auditoría, pero
--      NO se excluyen: son cuentas distintas con reservas, pagos y reseñas reales
--      (excluirlos hacía perder 15 reservas, 36 pagos y 6 reseñas).
--   3. El procedimiento se crea en el esquema stg (dw_ddl.sql borra el esquema dw).
--   4. nombre_mostrar con INITCAP y sin espacios repetidos.
--  Se puede ejecutar varias veces.
-- =====================================================================

DROP PROCEDURE IF EXISTS dw.sp_etl_dim_usuario();

CREATE OR REPLACE PROCEDURE stg.sp_etl_dim_usuario()
LANGUAGE plpgsql
AS $$
BEGIN
    CREATE TEMP TABLE tmp_usuarios_base ON COMMIT DROP AS
    SELECT
        u.id_usuario,
        u.tipo_persona,
        CASE
            WHEN u.tipo_persona = 'empresa'
                THEN REGEXP_REPLACE(TRIM(u.razon_social), '\s+', ' ', 'g')
            ELSE INITCAP(REGEXP_REPLACE(TRIM(u.nombres) || ' ' || TRIM(u.apellidos), '\s+', ' ', 'g'))
        END AS nombre_mostrar,
        LOWER(TRIM(u.correo)) AS correo_norm,
        u.estado_cuenta,
        u.fecha_registro::date AS fecha_registro,
        EXTRACT(YEAR FROM u.fecha_registro)::smallint AS anio_registro,
        ROW_NUMBER() OVER (PARTITION BY LOWER(TRIM(u.correo)) ORDER BY u.id_usuario) AS rn_correo,
        EXISTS (SELECT 1 FROM oltp.usuario_rol ur WHERE ur.id_usuario = u.id_usuario) AS tiene_rol
    FROM oltp.usuario u;

    -- Rechazos (se limpian primero para no duplicarlos al volver a ejecutar)
    DELETE FROM stg.rechazos WHERE tabla = 'oltp.usuario';

    -- Usuarios sin rol: se rechazan (no tienen reservas ni espacios)
    INSERT INTO stg.rechazos (tabla, id_origen, motivo)
    SELECT 'oltp.usuario', id_usuario::text, 'Usuario sin rol asignado'
    FROM tmp_usuarios_base
    WHERE NOT tiene_rol;

    -- Correos duplicados: solo auditoría, el usuario SÍ se carga
    INSERT INTO stg.rechazos (tabla, id_origen, motivo)
    SELECT 'oltp.usuario', id_usuario::text,
           'Correo duplicado (auditoría, se carga igual): ' || correo_norm
    FROM tmp_usuarios_base
    WHERE rn_correo > 1;

    -- Foto limpia con roles y ultima verificacion por tipo
    CREATE TEMP TABLE tmp_usuarios_limpios ON COMMIT DROP AS
    WITH roles AS (
        SELECT
            ur.id_usuario,
            BOOL_OR(LOWER(r.nombre_rol) LIKE '%arrendatario%') AS es_arrendatario,
            BOOL_OR(LOWER(r.nombre_rol) LIKE '%anfitri%')      AS es_anfitrion,
            BOOL_OR(LOWER(r.nombre_rol) LIKE '%admin%')        AS es_admin
        FROM oltp.usuario_rol ur
        JOIN oltp.rol r ON r.id_rol = ur.id_rol
        GROUP BY ur.id_usuario
    ),
    verif_ult AS (
        SELECT DISTINCT ON (id_usuario, tipo)
            id_usuario, tipo, estado
        FROM oltp.verificacion
        ORDER BY id_usuario, tipo, fecha_verificacion DESC NULLS LAST, id_verificacion DESC
    ),
    verif AS (
        SELECT
            id_usuario,
            BOOL_OR(tipo = 'correo'    AND estado = 'aprobada') AS correo_ok,
            BOOL_OR(tipo = 'telefono'  AND estado = 'aprobada') AS telefono_ok,
            BOOL_OR(tipo = 'identidad' AND estado = 'aprobada') AS identidad_ok
        FROM verif_ult
        GROUP BY id_usuario
    )
    SELECT
        b.id_usuario,
        b.tipo_persona,
        b.nombre_mostrar,
        r.es_arrendatario,
        r.es_anfitrion,
        r.es_admin,
        b.estado_cuenta,
        COALESCE(v.correo_ok, false)    AS correo_ok,
        COALESCE(v.telefono_ok, false)  AS telefono_ok,
        COALESCE(v.identidad_ok, false) AS identidad_ok,
        (COALESCE(v.correo_ok, false)::int
         + COALESCE(v.telefono_ok, false)::int
         + COALESCE(v.identidad_ok, false)::int)::smallint AS nivel_verificacion,
        b.fecha_registro,
        b.anio_registro
    FROM tmp_usuarios_base b
    JOIN roles r ON r.id_usuario = b.id_usuario
    LEFT JOIN verif v ON v.id_usuario = b.id_usuario
    WHERE b.tiene_rol;

    -- SCD1: actualiza atributos que no guardan historial
    UPDATE dw.dim_usuario d
    SET
        nombre_mostrar  = s.nombre_mostrar,
        es_arrendatario = s.es_arrendatario,
        es_anfitrion    = s.es_anfitrion,
        es_admin        = s.es_admin,
        correo_ok       = s.correo_ok,
        telefono_ok     = s.telefono_ok,
        identidad_ok    = s.identidad_ok
    FROM tmp_usuarios_limpios s
    WHERE d.id_usuario = s.id_usuario
      AND d.es_actual
      AND d.estado_cuenta = s.estado_cuenta
      AND d.nivel_verificacion = s.nivel_verificacion
      AND (
          d.nombre_mostrar <> s.nombre_mostrar
          OR d.es_arrendatario <> s.es_arrendatario
          OR d.es_anfitrion <> s.es_anfitrion
          OR d.es_admin <> s.es_admin
      );

    -- SCD2: cierra version anterior si cambio estado_cuenta o nivel_verificacion
    UPDATE dw.dim_usuario d
    SET fecha_fin = CURRENT_DATE - 1,
        es_actual = false
    FROM tmp_usuarios_limpios s
    WHERE d.id_usuario = s.id_usuario
      AND d.es_actual
      AND (d.estado_cuenta <> s.estado_cuenta OR d.nivel_verificacion <> s.nivel_verificacion);

    -- SCD2: inserta nuevos usuarios o nuevas versiones
    INSERT INTO dw.dim_usuario (
        id_usuario, tipo_persona, nombre_mostrar,
        es_arrendatario, es_anfitrion, es_admin,
        estado_cuenta, correo_ok, telefono_ok, identidad_ok,
        nivel_verificacion, fecha_registro, anio_registro,
        fecha_inicio, fecha_fin, es_actual
    )
    SELECT
        s.id_usuario, s.tipo_persona, s.nombre_mostrar,
        s.es_arrendatario, s.es_anfitrion, s.es_admin,
        s.estado_cuenta, s.correo_ok, s.telefono_ok, s.identidad_ok,
        s.nivel_verificacion, s.fecha_registro, s.anio_registro,
        CASE
            WHEN EXISTS (SELECT 1 FROM dw.dim_usuario d WHERE d.id_usuario = s.id_usuario)
            THEN CURRENT_DATE
            ELSE DATE '1900-01-01'
        END,
        DATE '9999-12-31',
        true
    FROM tmp_usuarios_limpios s
    WHERE NOT EXISTS (
        SELECT 1 FROM dw.dim_usuario d
        WHERE d.id_usuario = s.id_usuario AND d.es_actual
    );
END;
$$;

-- Ejecutar la carga
CALL stg.sp_etl_dim_usuario();

-- Verificación (esperado: 2640 usuarios vigentes = 2660 - 20 sin rol)
SELECT COUNT(*)                          AS filas,
       COUNT(*) FILTER (WHERE es_actual) AS vigentes,
       COUNT(DISTINCT id_usuario)        AS usuarios
FROM dw.dim_usuario;

SELECT motivo, COUNT(*) AS cantidad
FROM stg.rechazos
WHERE tabla = 'oltp.usuario'
GROUP BY motivo
ORDER BY cantidad DESC;
