-- Indices Parte 4: dim_usuario y fact_resenas

CREATE UNIQUE INDEX IF NOT EXISTS uq_dim_usuario_actual
    ON dw.dim_usuario (id_usuario)
    WHERE es_actual;

CREATE INDEX IF NOT EXISTS ix_dim_usuario_actual_filtros
    ON dw.dim_usuario (tipo_persona, nivel_verificacion)
    WHERE es_actual;

CREATE INDEX IF NOT EXISTS ix_dim_usuario_scd2
    ON dw.dim_usuario (id_usuario, fecha_inicio, fecha_fin);

CREATE INDEX IF NOT EXISTS ix_fact_resenas_anfitrion_calif
    ON dw.fact_resenas (sk_anfitrion, calificacion);

CREATE INDEX IF NOT EXISTS ix_fact_resenas_tiempo       ON dw.fact_resenas (sk_tiempo);
CREATE INDEX IF NOT EXISTS ix_fact_resenas_espacio      ON dw.fact_resenas (sk_espacio);
CREATE INDEX IF NOT EXISTS ix_fact_resenas_ubicacion    ON dw.fact_resenas (sk_ubicacion);
CREATE INDEX IF NOT EXISTS ix_fact_resenas_arrendatario ON dw.fact_resenas (sk_arrendatario);