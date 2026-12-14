"""
app/pages/1_Finanzas.py · Parte 1 (Finanzas)
Pantalla "Finanzas" del dashboard de Neighbor.

Fuente: vista dw.v_p1_pagos (sql/parte1/P1_05_kpis.sql), que une dw.fact_pagos
con dim_tiempo, dim_ubicacion y dim_metodo_pago.

KPIs:
- Ingresos por mes (cobrado bruto, reembolsos e ingreso neto)
- Comisión de Neighbor
- Lo que se pagó a los anfitriones
- Liquidaciones pendientes vs pagadas vs fallidas
- Tasa de pagos fallidos
- Ingresos por método de pago
"""

import sys
from pathlib import Path

import plotly.express as px
import plotly.graph_objects as go
import streamlit as st

# Permite importar app/db.py tanto desde Inicio.py como ejecutando esta página sola
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from db import consultar

COLOR_PRIMARIO = "#2563EB"
COLOR_OSCURO = "#1E3A8A"
COLOR_SECUNDARIO = "#0EA5E9"
COLOR_ALERTA = "#DC2626"
COLOR_OK = "#16A34A"
COLOR_PENDIENTE = "#F59E0B"


def dinero(x):
    return f"${x:,.0f}".replace(",", ".")


# ---------------------------------------------------------------------------
# Consultas al Data Warehouse (siempre parametrizadas)
# ---------------------------------------------------------------------------
@st.cache_data(ttl=300)
def cargar_opciones():
    meses = consultar("SELECT DISTINCT anio_mes FROM dw.v_p1_pagos ORDER BY anio_mes")
    lugares = consultar("SELECT DISTINCT region, ciudad FROM dw.dim_ubicacion ORDER BY region, ciudad")
    metodos = consultar("SELECT DISTINCT marca FROM dw.dim_metodo_pago ORDER BY marca")
    return meses["anio_mes"].tolist(), lugares, metodos["marca"].tolist()


FILTRO = """
    anio_mes BETWEEN %(desde)s AND %(hasta)s
    AND (%(regiones)s::text[] IS NULL OR region = ANY(%(regiones)s::text[]))
    AND (%(ciudades)s::text[] IS NULL OR ciudad = ANY(%(ciudades)s::text[]))
    AND (%(metodos)s::text[]  IS NULL OR metodo = ANY(%(metodos)s::text[]))
"""


@st.cache_data(ttl=300)
def kpi_mensual(p):
    return consultar(f"""
        SELECT anio_mes,
               COALESCE(SUM(monto_total) FILTER (WHERE estado_pago IN ('exitoso','reembolsado')), 0) AS cobrado_bruto,
               COALESCE(SUM(monto_total) FILTER (WHERE estado_pago = 'reembolsado'), 0)             AS reembolsos,
               COALESCE(SUM(monto_total) FILTER (WHERE estado_pago = 'exitoso'), 0)                 AS ingreso_neto,
               COALESCE(SUM(comision_plataforma) FILTER (WHERE estado_pago = 'exitoso'), 0)         AS comision_neighbor,
               COALESCE(SUM(monto_liquidado), 0)                                                    AS pagado_anfitriones,
               COUNT(*)                                                                             AS intentos,
               COUNT(*) FILTER (WHERE estado_pago = 'fallido')                                      AS fallidos
        FROM dw.v_p1_pagos
        WHERE {FILTRO}
        GROUP BY anio_mes
        ORDER BY anio_mes""", p)


@st.cache_data(ttl=300)
def liquidaciones(p):
    return consultar(f"""
        SELECT estado_liquidacion,
               COUNT(*)             AS pagos,
               SUM(monto_anfitrion) AS monto
        FROM dw.v_p1_pagos
        WHERE estado_pago = 'exitoso' AND {FILTRO}
        GROUP BY estado_liquidacion
        ORDER BY monto DESC""", p)


@st.cache_data(ttl=300)
def por_metodo(p):
    return consultar(f"""
        SELECT metodo,
               COALESCE(SUM(monto_total) FILTER (WHERE estado_pago = 'exitoso'), 0)          AS ingreso_neto,
               ROUND(100.0 * COUNT(*) FILTER (WHERE estado_pago = 'fallido') / COUNT(*), 2)  AS tasa_fallidos_pct
        FROM dw.v_p1_pagos
        WHERE {FILTRO}
        GROUP BY metodo
        ORDER BY ingreso_neto DESC""", p)


# ---------------------------------------------------------------------------
# Pantalla
# ---------------------------------------------------------------------------
st.set_page_config(page_title="Finanzas · Neighbor DW", page_icon="💵", layout="wide")
st.title("Finanzas")
st.caption("Parte 1 · fact_pagos · Grano: un intento de cobro. Fallidos marcados, reembolsos restados de los ingresos.")

try:
    meses, lugares, metodos = cargar_opciones()
except Exception as e:
    st.error(f"No se pudo leer el Data Warehouse: {e}")
    st.info("¿Ya corriste sql/parte1/P1_03_fact_pagos.sql y P1_05_kpis.sql?")
    st.stop()

if not meses:
    st.warning("dw.fact_pagos está vacía. Corre primero el ETL (sql/etl_run.sql).")
    st.stop()

# --- Filtros ---------------------------------------------------------------
with st.sidebar:
    st.header("Filtros")
    desde, hasta = st.select_slider("Rango de meses", options=meses, value=(meses[0], meses[-1]))
    regiones = st.multiselect("Región", sorted(lugares["region"].unique()))
    ciudades_disp = lugares if not regiones else lugares[lugares["region"].isin(regiones)]
    ciudades = st.multiselect("Ciudad", sorted(ciudades_disp["ciudad"].unique()))
    metodos_sel = st.multiselect("Método de pago", metodos)

p = {
    "desde": desde,
    "hasta": hasta,
    "regiones": regiones or None,
    "ciudades": ciudades or None,
    "metodos": metodos_sel or None,
}

df = kpi_mensual(p)
if df.empty:
    st.info("No hay pagos con esos filtros.")
    st.stop()

# --- Tarjetas --------------------------------------------------------------
tasa = 100 * df["fallidos"].sum() / df["intentos"].sum()
c1, c2, c3, c4, c5 = st.columns(5)
c1.metric("Ingreso neto", dinero(df["ingreso_neto"].sum()))
c2.metric("Reembolsos (restados)", dinero(df["reembolsos"].sum()))
c3.metric("Comisión de Neighbor", dinero(df["comision_neighbor"].sum()))
c4.metric("Pagado a anfitriones", dinero(df["pagado_anfitriones"].sum()))
c5.metric("Tasa de pagos fallidos", f"{tasa:.2f} %")

# --- Ingresos por mes ------------------------------------------------------
st.subheader("Ingresos por mes")
fig = go.Figure()
fig.add_bar(x=df["anio_mes"], y=df["ingreso_neto"], name="Ingreso neto", marker_color=COLOR_PRIMARIO)
fig.add_bar(x=df["anio_mes"], y=df["reembolsos"], name="Reembolsos", marker_color=COLOR_ALERTA)
fig.add_scatter(x=df["anio_mes"], y=df["comision_neighbor"], name="Comisión Neighbor",
                mode="lines", line=dict(color=COLOR_OSCURO, width=3))
fig.update_layout(barmode="stack", height=380, legend=dict(orientation="h", y=1.1),
                  yaxis_title="USD", xaxis_title=None, margin=dict(t=30, b=10))
st.plotly_chart(fig, use_container_width=True)

col_a, col_b = st.columns(2)

# --- Liquidaciones ---------------------------------------------------------
with col_a:
    st.subheader("Liquidaciones a anfitriones")
    liq = liquidaciones(p)
    colores = {"pagada": COLOR_OK, "pendiente": COLOR_PENDIENTE, "fallida": COLOR_ALERTA,
               "sin_liquidacion": "#94A3B8"}
    fig_l = px.pie(liq, names="estado_liquidacion", values="monto", hole=0.55,
                   color="estado_liquidacion", color_discrete_map=colores)
    fig_l.update_layout(height=340, margin=dict(t=10, b=10))
    st.plotly_chart(fig_l, use_container_width=True)
    st.dataframe(liq, hide_index=True, use_container_width=True)

# --- Por método de pago ----------------------------------------------------
with col_b:
    st.subheader("Ingresos por método de pago")
    met = por_metodo(p)
    fig_m = px.bar(met, x="ingreso_neto", y="metodo", orientation="h",
                   color_discrete_sequence=[COLOR_SECUNDARIO],
                   hover_data=["tasa_fallidos_pct"])
    fig_m.update_layout(height=340, yaxis=dict(autorange="reversed"), xaxis_title="USD",
                        yaxis_title=None, margin=dict(t=10, b=10))
    st.plotly_chart(fig_m, use_container_width=True)
    st.dataframe(met, hide_index=True, use_container_width=True)

# --- Tasa de fallidos por mes ----------------------------------------------
st.subheader("Tasa de pagos fallidos por mes")
df["tasa_fallidos_pct"] = 100 * df["fallidos"] / df["intentos"]
fig_f = px.line(df, x="anio_mes", y="tasa_fallidos_pct", markers=True,
                color_discrete_sequence=[COLOR_ALERTA])
fig_f.update_layout(height=300, yaxis_title="% fallidos", xaxis_title=None, margin=dict(t=10, b=10))
st.plotly_chart(fig_f, use_container_width=True)
