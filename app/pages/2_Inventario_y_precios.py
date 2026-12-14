"""
app/pages/2_Inventario_y_precios.py · Parte 2 (Oferta)
Pantalla "Inventario y precios" del dashboard de Neighbor.

Fuentes:
- dw.dim_espacio    (SCD Tipo 2: versiones vigentes e historial de cambios)
- dw.dim_ubicacion  (jerarquía geográfica limpia: país → región → ciudad → CP)
- stg.rechazos      (auditoría de espacios publicados sin foto principal)
"""

import sys
from pathlib import Path

import pandas as pd
import plotly.express as px
import streamlit as st

# Permite importar app/db.py tanto desde Inicio.py como ejecutando esta página sola
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from db import consultar

COLOR_PRIMARIO = "#2563EB"
COLOR_OSCURO = "#1E3A8A"
COLOR_SECUNDARIO = "#0EA5E9"
COLOR_ALERTA = "#DC2626"
ORDEN_TAMANOS = ["pequeño", "mediano", "grande", "extra grande"]


# ---------------------------------------------------------------------------
# Consultas al Data Warehouse
# ---------------------------------------------------------------------------
@st.cache_data(ttl=300)
def cargar_opciones():
    lugares = consultar(
        """
        SELECT DISTINCT region, ciudad
        FROM dw.dim_ubicacion
        ORDER BY region, ciudad;
        """
    )
    estados = consultar(
        """
        SELECT DISTINCT estado_publicacion
        FROM dw.dim_espacio
        WHERE es_actual = TRUE
        ORDER BY estado_publicacion;
        """
    )
    return lugares, estados["estado_publicacion"].tolist()


@st.cache_data(ttl=300)
def cargar_inventario(params):
    return consultar(
        """
        SELECT
            e.sk_espacio,
            e.id_espacio,
            e.titulo,
            u.pais,
            u.region,
            u.ciudad,
            u.codigo_postal,
            e.area_pie2,
            e.volumen_pie3,
            e.rango_tamano,
            e.capacidad_total,
            e.precio_mensual,
            e.precio_por_pie2,
            e.es_interior,
            e.es_climatizado,
            e.estado_publicacion,
            e.num_fotos,
            e.tiene_foto_principal
        FROM dw.dim_espacio e
        JOIN oltp.espacio oe      ON oe.id_espacio = e.id_espacio
        JOIN dw.dim_ubicacion u   ON u.id_ubicacion = oe.id_ubicacion
        WHERE e.es_actual = TRUE
          AND (%(regiones)s::text[] IS NULL OR u.region = ANY(%(regiones)s::text[]))
          AND (%(ciudades)s::text[] IS NULL OR u.ciudad = ANY(%(ciudades)s::text[]))
          AND (%(tamanos)s::text[]  IS NULL OR e.rango_tamano = ANY(%(tamanos)s::text[]))
          AND (%(estados)s::text[]  IS NULL OR e.estado_publicacion = ANY(%(estados)s::text[]))
          AND (%(interior)s::boolean IS NULL OR e.es_interior = %(interior)s::boolean)
          AND (%(clima)s::boolean    IS NULL OR e.es_climatizado = %(clima)s::boolean)
        ORDER BY u.region, u.ciudad, e.precio_mensual DESC;
        """,
        params,
    )


@st.cache_data(ttl=300)
def cargar_historial_scd2():
    return consultar(
        """
        SELECT
            d.id_espacio,
            d.titulo,
            u.ciudad,
            d.precio_mensual,
            d.capacidad_total,
            d.precio_por_pie2,
            d.fecha_inicio,
            d.fecha_fin,
            d.es_actual
        FROM dw.dim_espacio d
        JOIN oltp.espacio oe    ON oe.id_espacio = d.id_espacio
        JOIN dw.dim_ubicacion u ON u.id_ubicacion = oe.id_ubicacion
        WHERE d.id_espacio IN (
            SELECT id_espacio
            FROM dw.dim_espacio
            GROUP BY id_espacio
            HAVING COUNT(*) > 1
        )
        ORDER BY d.id_espacio, d.fecha_inicio;
        """
    )


def miles(x):
    return f"{x:,.0f}".replace(",", ".")


# ---------------------------------------------------------------------------
# Configuración de página
# ---------------------------------------------------------------------------
st.set_page_config(page_title="Inventario y precios · Neighbor", layout="wide")
st.title("Inventario y precios")
st.caption("Oferta vigente de espacios, estructura de precios, cobertura fotográfica e historial SCD Tipo 2.")

try:
    lugares, estados_disp = cargar_opciones()
except Exception as e:
    st.error(f"No se pudo conectar al Data Warehouse: {e}")
    st.stop()

# --- Filtros laterales -----------------------------------------------------
with st.sidebar:
    st.header("Filtros")
    regiones = st.multiselect("Región / Estado", sorted(lugares["region"].unique()), placeholder="Todas")
    ciudades_disp = lugares[lugares["region"].isin(regiones)] if regiones else lugares
    ciudades = st.multiselect("Ciudad", sorted(ciudades_disp["ciudad"].unique()), placeholder="Todas")
    tamanos = st.multiselect("Rango de tamaño", ORDEN_TAMANOS, placeholder="Todos")
    estados = st.multiselect("Estado publicación", estados_disp, placeholder="Todos")
    tipo = st.radio("Tipo de espacio", ["Todos", "Interior", "Exterior"], horizontal=True)
    clima = st.radio("Climatizado", ["Todos", "Sí", "No"], horizontal=True)

    if st.button("Recargar datos"):
        st.cache_data.clear()
        st.rerun()

params = {
    "regiones": regiones or None,
    "ciudades": ciudades or None,
    "tamanos": tamanos or None,
    "estados": estados or None,
    "interior": None if tipo == "Todos" else (tipo == "Interior"),
    "clima": None if clima == "Todos" else (clima == "Sí"),
}

df = cargar_inventario(params)
if df.empty:
    st.info("No hay espacios para esta combinación de filtros.")
    st.stop()

df["tipo_espacio"] = df["es_interior"].map({True: "Interior", False: "Exterior"})
df["climatizacion"] = df["es_climatizado"].map({True: "Climatizado", False: "Sin clima"})
df["foto_estado"] = df["tiene_foto_principal"].map({True: "Con foto principal", False: "Sin foto principal"})

# --- Tarjetas KPI ----------------------------------------------------------
pub_sin_foto = int(((df["estado_publicacion"] == "publicado") & (~df["tiene_foto_principal"])).sum())
total_publicados = int((df["estado_publicacion"] == "publicado").sum())
pct_sin_foto = (100.0 * pub_sin_foto / total_publicados) if total_publicados else 0.0

c1, c2, c3, c4, c5 = st.columns(5)
c1.metric("Espacios vigentes", miles(len(df)))
c2.metric("Capacidad total (cupos)", miles(df["capacidad_total"].sum()))
c3.metric("Precio mensual prom.", f"USD {df['precio_mensual'].mean():,.2f}")
c4.metric("Precio prom. / pie²", f"USD {df['precio_por_pie2'].mean():.3f}")
c5.metric(
    "Publicados sin foto ppal.",
    f"{pub_sin_foto} ({pct_sin_foto:.1f} %)",
    help="Espacios en estado 'publicado' auditados sin foto principal (tiene_foto_principal = FALSE)",
)

# --- Fila 1: Top ciudades + Precio por tamaño y climatización --------------
g1, g2 = st.columns(2)

with g1:
    por_ciudad = (
        df.groupby("ciudad", as_index=False)
        .agg(
            espacios=("id_espacio", "count"),
            capacidad=("capacidad_total", "sum"),
            precio_prom=("precio_mensual", "mean"),
        )
        .sort_values("espacios", ascending=False)
        .head(12)
        .iloc[::-1]
    )
    fig = px.bar(
        por_ciudad,
        x="espacios",
        y="ciudad",
        orientation="h",
        hover_data={"precio_prom": ":.2f", "capacidad": True},
        labels={"espacios": "Cantidad de espacios", "ciudad": "", "precio_prom": "Precio prom. (USD)"},
        title="Top 12 ciudades por inventario de espacios",
    )
    fig.update_traces(marker_color=COLOR_PRIMARIO)
    st.plotly_chart(fig, width="stretch")

with g2:
    por_tamano = (
        df.groupby(["rango_tamano", "climatizacion"], as_index=False)["precio_mensual"]
        .mean()
    )
    fig = px.bar(
        por_tamano,
        x="rango_tamano",
        y="precio_mensual",
        color="climatizacion",
        barmode="group",
        category_orders={"rango_tamano": ORDEN_TAMANOS},
        color_discrete_map={"Climatizado": COLOR_OSCURO, "Sin clima": COLOR_SECUNDARIO},
        labels={"rango_tamano": "Rango de tamaño", "precio_mensual": "Precio mensual prom. (USD)", "climatizacion": ""},
        title="Precio mensual promedio por tamaño y climatización",
    )
    st.plotly_chart(fig, width="stretch")

# --- Fila 2: Precio/pie² (Interior vs Exterior) + Auditoría de fotos -------
g3, g4 = st.columns(2)

with g3:
    fig = px.box(
        df,
        x="tipo_espacio",
        y="precio_por_pie2",
        color="climatizacion",
        color_discrete_map={"Climatizado": COLOR_PRIMARIO, "Sin clima": "#93C5FD"},
        labels={"tipo_espacio": "Tipo de espacio", "precio_por_pie2": "Precio por pie² (USD)", "climatizacion": ""},
        title="Distribución de precio por pie² (Interior vs Exterior)",
    )
    st.plotly_chart(fig, width="stretch")

with g4:
    fotos = (
        df.groupby(["estado_publicacion", "foto_estado"], as_index=False)["id_espacio"]
        .count()
        .rename(columns={"id_espacio": "espacios"})
    )
    fig = px.bar(
        fotos,
        x="estado_publicacion",
        y="espacios",
        color="foto_estado",
        barmode="stack",
        color_discrete_map={"Con foto principal": COLOR_PRIMARIO, "Sin foto principal": COLOR_ALERTA},
        labels={"estado_publicacion": "Estado de publicación", "espacios": "Espacios", "foto_estado": ""},
        title="Calidad del inventario: cobertura de foto principal",
    )
    st.plotly_chart(fig, width="stretch")

# --- Fila 3: Jerarquía geográfica Región → Ciudad --------------------------
geo = (
    df.groupby(["region", "ciudad"], as_index=False)
    .agg(
        capacidad=("capacidad_total", "sum"),
        precio_prom=("precio_mensual", "mean"),
        espacios=("id_espacio", "count"),
    )
)
fig = px.treemap(
    geo,
    path=["region", "ciudad"],
    values="capacidad",
    color="precio_prom",
    color_continuous_scale="Blues",
    hover_data={"espacios": True, "precio_prom": ":.2f"},
    labels={"precio_prom": "Precio prom. (USD)", "capacidad": "Capacidad (cupos)"},
    title="Jerarquía geográfica: Región → Ciudad (tamaño = capacidad, color = precio promedio)",
)
st.plotly_chart(fig, width="stretch")

# --- Sección SCD Tipo 2 ----------------------------------------------------
st.subheader("Historial SCD Tipo 2 (dw.dim_espacio)")
hist = cargar_historial_scd2()
if hist.empty:
    st.info("Aún no existen versiones históricas. Ejecuta sql/parte2/04_simular_cambios.sql y vuelve a correr el ETL.")
else:
    n_espacios_hist = hist["id_espacio"].nunique()
    st.caption(
        f"Se muestran {len(hist)} versiones correspondientes a {n_espacios_hist} espacios que "
        "cambiaron de precio mensual o capacidad total sin perder su historial."
    )
    hist_mostrar = hist.rename(
        columns={
            "id_espacio": "ID Espacio",
            "titulo": "Título",
            "ciudad": "Ciudad",
            "precio_mensual": "Precio mensual (USD)",
            "capacidad_total": "Capacidad",
            "precio_por_pie2": "USD / pie²",
            "fecha_inicio": "Vigencia desde",
            "fecha_fin": "Vigencia hasta",
            "es_actual": "Es actual",
        }
    )
    st.dataframe(hist_mostrar, width="stretch", hide_index=True)

# --- Tabla de detalle + descarga CSV ---------------------------------------
st.subheader("Detalle del inventario vigente")
detalle = df[
    [
        "id_espacio", "titulo", "region", "ciudad", "codigo_postal",
        "rango_tamano", "area_pie2", "capacidad_total", "precio_mensual",
        "precio_por_pie2", "tipo_espacio", "climatizacion",
        "estado_publicacion", "num_fotos", "tiene_foto_principal",
    ]
].rename(
    columns={
        "id_espacio": "ID",
        "titulo": "Título",
        "region": "Región",
        "ciudad": "Ciudad",
        "codigo_postal": "CP",
        "rango_tamano": "Tamaño",
        "area_pie2": "Área (pie²)",
        "capacidad_total": "Capacidad",
        "precio_mensual": "Precio (USD)",
        "precio_por_pie2": "USD / pie²",
        "tipo_espacio": "Tipo",
        "climatizacion": "Clima",
        "estado_publicacion": "Estado",
        "num_fotos": "Fotos",
        "tiene_foto_principal": "Foto ppal.",
    }
)
st.dataframe(detalle, width="stretch", hide_index=True)
st.download_button(
    "Descargar CSV",
    detalle.to_csv(index=False).encode("utf-8"),
    file_name="inventario_y_precios_neighbor.csv",
    mime="text/csv",
)