CREATE OR REPLACE PROCEDURE dw.sp_etl_fact_resenas()
LANGUAGE plpgsql
AS $$
BEGIN
    INSERT INTO dw.fact_resenas (
        id_resena, sk_tiempo, sk_espacio, sk_ubicacion,
        sk_categoria, sk_arrendatario, sk_anfitrion,
        id_reserva, calificacion, tiene_comentario
    )
    SELECT
        re.id_resena,
        dt.sk_tiempo,
        de.sk_espacio,
        du.sk_ubicacion,
        dc.sk_categoria,
        da.sk_usuario,
        dh.sk_usuario,
        re.id_reserva,
        re.calificacion,
        COALESCE(TRIM(re.comentario), '') <> ''
    FROM oltp.resena re
    JOIN oltp.reserva r          ON r.id_reserva = re.id_reserva
    JOIN oltp.espacio e          ON e.id_espacio = r.id_espacio
    JOIN oltp.ubicacion u        ON u.id_ubicacion = e.id_ubicacion
    JOIN dw.dim_tiempo dt        ON dt.fecha = re.fecha_resena::date
    JOIN dw.dim_ubicacion du     ON du.id_ubicacion = u.id_ubicacion
    JOIN dw.dim_categoria_uso dc ON dc.id_categoria = r.id_categoria
    JOIN dw.dim_espacio de       ON de.id_espacio = e.id_espacio
                                AND re.fecha_resena::date BETWEEN de.fecha_inicio AND de.fecha_fin
    JOIN dw.dim_arrendatario da  ON da.id_usuario = r.id_usuario
                                AND re.fecha_resena::date BETWEEN da.fecha_inicio AND da.fecha_fin
    JOIN dw.dim_anfitrion dh     ON dh.id_usuario = u.id_usuario
                                AND re.fecha_resena::date BETWEEN dh.fecha_inicio AND dh.fecha_fin
    WHERE NOT EXISTS (
        SELECT 1 FROM dw.fact_resenas fr WHERE fr.id_resena = re.id_resena
    );
END;
$$;