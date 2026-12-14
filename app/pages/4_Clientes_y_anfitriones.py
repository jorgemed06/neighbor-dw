import sys
from pathlib import Path

import plotly.express as px
import streamlit as st

# Permite importar app/db.py tanto desde Inicio.py como ejecutando esta página sola
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from db import consultar

st.set_page_config(page_title="Clientes y anfitriones", layout="wide")
st.title("Clientes y anfitriones")

# Filtros laterales
st.sidebar.header("Filtros")
# Valores reales de dw.dim_usuario: tipo_persona = individual | empresa
#                                    estado_cuenta = activa | suspendida | cerrada
TIPOS = {"Todos": None, "Persona natural": "individual", "Empresa": "empresa"}
ESTADOS = {"Todos": None, "Activa": "activa", "Suspendida": "suspendida", "Cerrada": "cerrada"}
tipo_persona = TIPOS[st.sidebar.selectbox("Tipo de persona", list(TIPOS))]
estado_cuenta = ESTADOS[st.sidebar.selectbox("Estado de cuenta", list(ESTADOS))]

filtros = ["u.es_actual = TRUE"]
params = []

if tipo_persona is not None:
    filtros.append("u.tipo_persona = %s")
    params.append(tipo_persona)

if estado_cuenta is not None:
    filtros.append("u.estado_cuenta = %s")
    params.append(estado_cuenta)

where_u = " AND ".join(filtros)

# KPIs principales
kpi_u = consultar(
    f"""
    SELECT
        COUNT(*) AS total_usuarios,
        COUNT(*) FILTER (WHERE es_anfitrion) AS anfitriones,
        COUNT(*) FILTER (WHERE es_arrendatario) AS arrendatarios,
        ROUND(100.0 * COUNT(*) FILTER (WHERE nivel_verificacion = 3) / NULLIF(COUNT(*), 0), 1) AS pct_verif_completa
    FROM dw.dim_usuario u
    WHERE {where_u}
    """,
    params,
)

kpi_r = consultar(
    """
    SELECT
        COUNT(*) AS total_resenas,
        ROUND(AVG(calificacion)::numeric, 2) AS prom_calif,
        ROUND(100.0 * COUNT(*) FILTER (WHERE tiene_comentario) / NULLIF(COUNT(*), 0), 1) AS pct_comentario
    FROM dw.fact_resenas
    """
)

c1, c2, c3, c4 = st.columns(4)
c1.metric("Usuarios actuales", int(kpi_u.loc[0, "total_usuarios"] or 0))
c2.metric("Anfitriones", int(kpi_u.loc[0, "anfitriones"] or 0))
c3.metric("Verificación completa", f"{kpi_u.loc[0, 'pct_verif_completa'] or 0}%")
c4.metric("Calificación promedio", kpi_r.loc[0, "prom_calif"] or 0)

st.divider()

# 1. Verificacion de usuarios
st.subheader("Verificación de cuentas")
col1, col2 = st.columns(2)

df_verif = consultar(
    f"""
    SELECT
        nivel_verificacion,
        COUNT(*) AS usuarios
    FROM dw.dim_usuario u
    WHERE {where_u}
    GROUP BY nivel_verificacion
    ORDER BY nivel_verificacion
    """,
    params,
)

if not df_verif.empty:
    fig_verif = px.bar(
        df_verif,
        x="nivel_verificacion",
        y="usuarios",
        text="usuarios",
        labels={"nivel_verificacion": "Nivel de verificación (0-3)", "usuarios": "Usuarios"},
    )
    col1.plotly_chart(fig_verif, width="stretch")
else:
    col1.info("Sin datos de usuarios para los filtros seleccionados.")

df_checks = consultar(
    f"""
    SELECT 'Correo' AS tipo, COUNT(*) FILTER (WHERE correo_ok) AS aprobados FROM dw.dim_usuario u WHERE {where_u}
    UNION ALL
    SELECT 'Teléfono', COUNT(*) FILTER (WHERE telefono_ok) FROM dw.dim_usuario u WHERE {where_u}
    UNION ALL
    SELECT 'Identidad', COUNT(*) FILTER (WHERE identidad_ok) FROM dw.dim_usuario u WHERE {where_u}
    """,
    params * 3,
)

if not df_checks.empty:
    fig_checks = px.bar(
        df_checks,
        x="tipo",
        y="aprobados",
        text="aprobados",
        labels={"tipo": "Tipo de verificación", "aprobados": "Aprobadas"},
    )
    col2.plotly_chart(fig_checks, width="stretch")

st.divider()

# 2. Mejores anfitriones y clientes frecuentes
col3, col4 = st.columns(2)

with col3:
    st.subheader("Mejores anfitriones")
    df_anf = consultar(
        """
        SELECT
            h.nombre_mostrar AS anfitrion,
            h.nivel_verificacion AS verif,
            COUNT(*) AS resenas,
            ROUND(AVG(fr.calificacion)::numeric, 2) AS promedio
        FROM dw.fact_resenas fr
        JOIN dw.dim_anfitrion h ON h.sk_usuario = fr.sk_anfitrion
        GROUP BY h.nombre_mostrar, h.nivel_verificacion
        HAVING COUNT(*) >= 2
        ORDER BY promedio DESC, resenas DESC
        LIMIT 10
        """
    )
    if not df_anf.empty:
        st.dataframe(df_anf, width="stretch", hide_index=True)
    else:
        st.info("Todavía no hay suficientes reseñas cargadas en fact_resenas.")

with col4:
    st.subheader("Clientes frecuentes")
    df_cli = consultar(
        """
        SELECT
            a.nombre_mostrar AS cliente,
            a.tipo_persona AS tipo,
            COUNT(DISTINCT fr.id_reserva) AS reservas_resenadas,
            ROUND(AVG(fr.calificacion)::numeric, 2) AS calif_otorgada
        FROM dw.fact_resenas fr
        JOIN dw.dim_arrendatario a ON a.sk_usuario = fr.sk_arrendatario
        GROUP BY a.nombre_mostrar, a.tipo_persona
        ORDER BY reservas_resenadas DESC
        LIMIT 10
        """
    )
    if not df_cli.empty:
        st.dataframe(df_cli, width="stretch", hide_index=True)
    else:
        st.info("Todavía no hay datos de actividad de clientes en fact_resenas.")

st.divider()

# 3. Analisis de resenas
st.subheader("Reseñas")
col5, col6 = st.columns(2)

df_calif = consultar(
    """
    SELECT
        calificacion,
        COUNT(*) AS cantidad
    FROM dw.fact_resenas
    GROUP BY calificacion
    ORDER BY calificacion
    """
)

if not df_calif.empty:
    fig_calif = px.bar(
        df_calif,
        x="calificacion",
        y="cantidad",
        text="cantidad",
        labels={"calificacion": "Estrellas", "cantidad": "Reseñas"},
    )
    col5.plotly_chart(fig_calif, width="stretch")
else:
    col5.info("Sin reseñas cargadas.")

df_mes = consultar(
    """
    SELECT
        DATE_TRUNC('month', dt.fecha)::date AS mes,
        COUNT(*) AS resenas,
        ROUND(AVG(fr.calificacion)::numeric, 2) AS promedio
    FROM dw.fact_resenas fr
    JOIN dw.dim_tiempo dt ON dt.sk_tiempo = fr.sk_tiempo
    GROUP BY 1
    ORDER BY 1
    """
)

if not df_mes.empty:
    fig_mes = px.line(
        df_mes,
        x="mes",
        y="resenas",
        markers=True,
        labels={"mes": "Mes", "resenas": "Cantidad de reseñas"},
    )
    col6.plotly_chart(fig_mes, width="stretch")
else:
    col6.info("Sin serie temporal de reseñas.")

# 4. Historial SCD2 de dim_usuario
with st.expander("Ver cambios históricos de usuarios (SCD Tipo 2)"):
    df_hist = consultar(
        """
        SELECT
            id_usuario, nombre_mostrar, estado_cuenta,
            nivel_verificacion, fecha_inicio, fecha_fin, es_actual
        FROM dw.dim_usuario
        WHERE id_usuario IN (
            SELECT id_usuario
            FROM dw.dim_usuario
            GROUP BY id_usuario
            HAVING COUNT(*) > 1
        )
        ORDER BY id_usuario, fecha_inicio
        """
    )
    if not df_hist.empty:
        st.dataframe(df_hist, width="stretch", hide_index=True)
    else:
        st.info("Aún no se han registrado cambios históricos en dim_usuario.")