"""
app/pages/3_Ocupacion_y_demanda.py · Parte 3 (Demanda)
Pantalla "Ocupación y demanda" del dashboard de Neighbor.

Fuentes (vistas materializadas creadas en sql/parte3/p3_06_kpis.sql):
  - dw.mv_p3_ocupacion_mensual       (desde fact_ocupacion)
  - dw.mv_p3_demanda_categoria_plan  (desde fact_pagos)

Conexión: usa st.secrets["postgres"] si existe (archivo .streamlit/secrets.toml)
o, si no, las variables de entorno PGHOST, PGPORT, PGDATABASE, PGUSER, PGPASSWORD.
Si el esqueleto de la app (Parte 2) ya trae su propia función de conexión,
basta con reemplazar obtener_conexion() por la de ellos.

Ejecutar sola para probar:   streamlit run app/pages/3_Ocupacion_y_demanda.py
"""

import os

import pandas as pd
import plotly.express as px
import plotly.graph_objects as go
import psycopg2
import streamlit as st

COLOR_OCUPACION = "#2563EB"
COLOR_NUEVAS = "#2563EB"
COLOR_CANCELADAS = "#DC2626"


# ---------------------------------------------------------------------------
# Conexión y consultas
# ---------------------------------------------------------------------------
@st.cache_resource
def obtener_conexion():
    try:
        cfg = dict(st.secrets["postgres"])
    except Exception:
        cfg = {
            "host": os.getenv("PGHOST", "localhost"),
            "port": os.getenv("PGPORT", "5432"),
            "dbname": os.getenv("PGDATABASE", "neighbor"),
            "user": os.getenv("PGUSER", "postgres"),
            "password": os.getenv("PGPASSWORD", ""),
        }
    conn = psycopg2.connect(**cfg)
    conn.autocommit = True
    return conn


def consultar(sql, params=None):
    """Ejecuta una consulta parametrizada (nunca se arma SQL concatenando texto del usuario)."""
    conn = obtener_conexion()
    with conn.cursor() as cur:
        cur.execute(sql, params)
        columnas = [c.name for c in cur.description]
        return pd.DataFrame(cur.fetchall(), columns=columnas)


@st.cache_data(ttl=600)
def opciones_filtros():
    meses = consultar("SELECT DISTINCT anio_mes FROM dw.mv_p3_ocupacion_mensual ORDER BY anio_mes")
    lugares = consultar("SELECT DISTINCT region, ciudad FROM dw.mv_p3_ocupacion_mensual ORDER BY region, ciudad")
    return meses["anio_mes"].tolist(), lugares


# Filtro común: rango de meses + regiones + ciudades.
# "%(x)s IS NULL OR ..." permite que un filtro vacío signifique "todos".
WHERE_COMUN = """
    anio_mes BETWEEN %(desde)s AND %(hasta)s
    AND (%(regiones)s::text[] IS NULL OR region = ANY(%(regiones)s::text[]))
    AND (%(ciudades)s::text[] IS NULL OR ciudad = ANY(%(ciudades)s::text[]))
"""

WHERE_ESPACIO = """
    AND (%(interior)s::boolean IS NULL OR es_interior = %(interior)s::boolean)
    AND (%(clima)s::boolean    IS NULL OR es_climatizado = %(clima)s::boolean)
"""


@st.cache_data(ttl=600)
def ocupacion_mensual(p):
    return consultar(f"""
        SELECT anio_mes,
               SUM(capacidad)           AS capacidad,
               SUM(cupos_ocupados)      AS cupos_ocupados,
               SUM(cupos_libres)        AS cupos_libres,
               SUM(reservas_nuevas)     AS nuevas,
               SUM(reservas_canceladas) AS canceladas
        FROM dw.mv_p3_ocupacion_mensual
        WHERE {WHERE_COMUN} {WHERE_ESPACIO}
        GROUP BY anio_mes
        ORDER BY anio_mes""", p)


@st.cache_data(ttl=600)
def ocupacion_por_ciudad(p, mes):
    q = dict(p, mes=mes)
    return consultar(f"""
        SELECT region, ciudad,
               SUM(espacios)       AS espacios,
               SUM(capacidad)      AS capacidad,
               SUM(cupos_ocupados) AS cupos_ocupados,
               SUM(cupos_libres)   AS cupos_libres
        FROM dw.mv_p3_ocupacion_mensual
        WHERE anio_mes = %(mes)s
          AND (%(regiones)s::text[] IS NULL OR region = ANY(%(regiones)s::text[]))
          AND (%(ciudades)s::text[] IS NULL OR ciudad = ANY(%(ciudades)s::text[]))
          {WHERE_ESPACIO}
        GROUP BY region, ciudad
        ORDER BY cupos_libres DESC""", q)


@st.cache_data(ttl=600)
def demanda_categoria_plan(p):
    return consultar(f"""
        SELECT grupo, categoria, plan, tiene_plan,
               SUM(cobros)            AS cobros,
               SUM(ingresos)          AS ingresos,
               SUM(comision_neighbor) AS comision_neighbor,
               SUM(ingresos_planes)   AS ingresos_planes
        FROM dw.mv_p3_demanda_categoria_plan
        WHERE {WHERE_COMUN}
        GROUP BY grupo, categoria, plan, tiene_plan""", p)


def pct(a, b):
    return 100.0 * a / b if b else 0.0


def miles(x):
    return f"{x:,.0f}".replace(",", ".")


# ---------------------------------------------------------------------------
# Página
# ---------------------------------------------------------------------------
st.set_page_config(page_title="Ocupación y demanda · Neighbor", layout="wide")
st.title("Ocupación y demanda")
st.caption("Inventario de cupos, tendencia de reservas y uso de planes de protección.")

try:
    meses, lugares = opciones_filtros()
except Exception as e:
    st.error(f"No se pudo leer el Data Warehouse. ¿Se ejecutaron p3_04 a p3_06? Detalle: {e}")
    st.stop()

if not meses:
    st.warning("dw.mv_p3_ocupacion_mensual está vacía. Ejecuta el ETL y CALL stg.refrescar_kpis_p3().")
    st.stop()

# --- Filtros ---------------------------------------------------------------
with st.sidebar:
    st.header("Filtros")
    desde, hasta = st.select_slider("Rango de meses", options=meses,
                                    value=(meses[max(0, len(meses) - 12)], meses[-1]))
    regiones = st.multiselect("Región", sorted(lugares["region"].unique()), placeholder="Todas")
    ciudades_disp = lugares[lugares["region"].isin(regiones)] if regiones else lugares
    ciudades = st.multiselect("Ciudad", sorted(ciudades_disp["ciudad"].unique()), placeholder="Todas")
    tipo = st.radio("Tipo de espacio", ["Todos", "Interior", "Exterior"], horizontal=True)
    clima = st.radio("Climatizado", ["Todos", "Sí", "No"], horizontal=True)

params = {
    "desde": desde,
    "hasta": hasta,
    "regiones": regiones or None,
    "ciudades": ciudades or None,
    "interior": None if tipo == "Todos" else (tipo == "Interior"),
    "clima": None if clima == "Todos" else (clima == "Sí"),
}

ocup = ocupacion_mensual(params)
if ocup.empty:
    st.info("No hay datos para esta combinación de filtros.")
    st.stop()

for col in ["capacidad", "cupos_ocupados", "cupos_libres", "nuevas", "canceladas"]:
    ocup[col] = ocup[col].astype(float)
ocup["tasa"] = ocup.apply(lambda r: pct(r.cupos_ocupados, r.capacidad), axis=1)

ultimo = ocup.iloc[-1]
anterior = ocup.iloc[-2] if len(ocup) > 1 else None
demanda = demanda_categoria_plan(params)

# --- Tarjetas KPI ----------------------------------------------------------
c1, c2, c3, c4, c5 = st.columns(5)
c1.metric(f"Tasa de ocupación ({ultimo.anio_mes})", f"{ultimo.tasa:.1f} %",
          None if anterior is None else f"{ultimo.tasa - anterior.tasa:+.1f} pp vs mes anterior")
c2.metric(f"Cupos libres ({ultimo.anio_mes})", miles(ultimo.cupos_libres),
          help="Inventario disponible al cierre del último mes del rango")
c3.metric("Reservas nuevas", miles(ocup["nuevas"].sum()), help="Reservas creadas en el rango")
c4.metric("Tasa de cancelación", f"{pct(ocup['canceladas'].sum(), ocup['nuevas'].sum()):.1f} %",
          help="Reservas canceladas / reservas nuevas en el rango")
if demanda.empty:
    c5.metric("Cobros con plan", "—", help="Requiere fact_pagos (Parte 1)")
else:
    demanda["cobros"] = demanda["cobros"].astype(float)
    con_plan = demanda.loc[demanda["tiene_plan"], "cobros"].sum()
    c5.metric("Cobros con plan", f"{pct(con_plan, demanda['cobros'].sum()):.1f} %",
              help="% de cobros exitosos que incluyen plan de protección")

# --- Fila 1: tendencia de ocupación + nuevas vs canceladas ------------------
g1, g2 = st.columns(2)
with g1:
    fig = px.line(ocup, x="anio_mes", y="tasa", markers=True,
                  labels={"anio_mes": "Mes", "tasa": "Tasa de ocupación (%)"},
                  title="Tasa de ocupación mensual")
    fig.update_traces(line_color=COLOR_OCUPACION)
    fig.update_yaxes(range=[0, 100], ticksuffix=" %")
    st.plotly_chart(fig, width="stretch")
with g2:
    fig = go.Figure()
    fig.add_bar(x=ocup["anio_mes"], y=ocup["nuevas"], name="Nuevas", marker_color=COLOR_NUEVAS)
    fig.add_bar(x=ocup["anio_mes"], y=ocup["canceladas"], name="Canceladas", marker_color=COLOR_CANCELADAS)
    fig.update_layout(title="Reservas nuevas vs canceladas", barmode="group",
                      xaxis_title="Mes", yaxis_title="Reservas", legend_title=None)
    st.plotly_chart(fig, width="stretch")

# --- Fila 2: inventario por ciudad + uso de planes ---------------------------
g3, g4 = st.columns(2)
por_ciudad = ocupacion_por_ciudad(params, ultimo.anio_mes)
with g3:
    top = por_ciudad.head(10).iloc[::-1]
    fig = px.bar(top, x="cupos_libres", y="ciudad", orientation="h",
                 labels={"cupos_libres": "Cupos libres", "ciudad": ""},
                 title=f"Ciudades con más cupos libres ({ultimo.anio_mes})")
    fig.update_traces(marker_color=COLOR_OCUPACION)
    st.plotly_chart(fig, width="stretch")
with g4:
    if demanda.empty:
        st.info("El uso de planes se mostrará cuando la Parte 1 cargue fact_pagos.")
    else:
        planes = demanda.groupby("plan", as_index=False)["cobros"].sum().sort_values("cobros", ascending=False)
        colores_plan = {"Sin Plan": "#9CA3AF", "Protección Básica": "#93C5FD",
                        "Protección Estándar": "#3B82F6", "Protección Premium": "#1E3A8A"}
        fig = px.pie(planes, names="plan", values="cobros", hole=0.5, color="plan",
                     color_discrete_map=colores_plan, title="Uso de planes de protección (cobros)")
        st.plotly_chart(fig, width="stretch")

# --- Fila 3: ingresos por grupo → categoría (jerarquía) ----------------------
if not demanda.empty:
    demanda["ingresos"] = demanda["ingresos"].astype(float)
    por_cat = demanda.groupby(["grupo", "categoria"], as_index=False)["ingresos"].sum()
    fig = px.sunburst(por_cat, path=["grupo", "categoria"], values="ingresos", color="grupo",
                      color_discrete_sequence=["#1E3A8A", "#2563EB", "#0EA5E9", "#14B8A6", "#9CA3AF"],
                      title="Ingresos por grupo y categoría de uso")
    fig.update_traces(hovertemplate="%{label}<br>USD %{value:,.0f}<extra></extra>")
    st.plotly_chart(fig, width="stretch")

# --- Detalle por ciudad -------------------------------------------------------
st.subheader(f"Detalle por ciudad · {ultimo.anio_mes}")
detalle = por_ciudad.copy()
detalle["tasa"] = (100.0 * detalle["cupos_ocupados"].astype(float)
                  / detalle["capacidad"].astype(float)).round(1)
detalle = detalle.rename(columns={"region": "Región", "ciudad": "Ciudad", "espacios": "Espacios",
                                  "capacidad": "Capacidad (cupos)", "cupos_ocupados": "Cupos ocupados",
                                  "cupos_libres": "Cupos libres", "tasa": "Tasa de ocupación (%)"})
st.dataframe(detalle, width="stretch", hide_index=True)
st.download_button("Descargar CSV", detalle.to_csv(index=False).encode("utf-8"),
                   file_name=f"ocupacion_por_ciudad_{ultimo.anio_mes}.csv", mime="text/csv")
