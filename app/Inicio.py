"""
app/Inicio.py · Esqueleto principal del dashboard analítico de Neighbor DW.
Ejecutar desde la raíz del repo:
    PGPASSWORD=tu_clave python -m streamlit run app/Inicio.py
"""

import streamlit as st
from db import consultar

st.set_page_config(
    page_title="Neighbor · Data Warehouse",
    page_icon="📦",
    layout="wide",
)

st.title("Neighbor · Panel Analítico del Data Warehouse")
st.caption("Modelo constelación en PostgreSQL (esquema dw) · Navega por las páginas desde el menú izquierdo.")

# --- Resumen de módulos del equipo -----------------------------------------
m1, m2, m3, m4 = st.columns(4)
m1.info("**Parte 1 · Finanzas**\n\nPagos, ingresos, comisiones y liquidaciones.")
m2.info("**Parte 2 · Inventario y precios**\n\nEspacios, precios, ubicaciones y SCD Tipo 2.")
m3.info("**Parte 3 · Ocupación y demanda**\n\nCupos, reservas, categorías y planes.")
m4.info("**Parte 4 · Usuarios y calidad**\n\nAnfitriones, arrendatarios y reseñas.")

# --- Estado de carga del DW ------------------------------------------------
st.subheader("Estado de carga del Data Warehouse")

if st.sidebar.button("Recargar estado del DW"):
    st.cache_data.clear()
    st.rerun()

try:
    df_estado = consultar(
        """
        SELECT 'P1' AS parte, 'dw.dim_tiempo'          AS tabla, COUNT(*) AS filas FROM dw.dim_tiempo
        UNION ALL SELECT 'P1', 'dw.dim_metodo_pago',     COUNT(*) FROM dw.dim_metodo_pago
        UNION ALL SELECT 'P1', 'dw.fact_pagos',          COUNT(*) FROM dw.fact_pagos
        UNION ALL SELECT 'P2', 'dw.dim_ubicacion',       COUNT(*) FROM dw.dim_ubicacion
        UNION ALL SELECT 'P2', 'dw.dim_espacio (SCD2)',  COUNT(*) FROM dw.dim_espacio
        UNION ALL SELECT 'P3', 'dw.dim_categoria_uso',   COUNT(*) FROM dw.dim_categoria_uso
        UNION ALL SELECT 'P3', 'dw.dim_plan_proteccion', COUNT(*) FROM dw.dim_plan_proteccion
        UNION ALL SELECT 'P3', 'dw.fact_ocupacion',      COUNT(*) FROM dw.fact_ocupacion
        UNION ALL SELECT 'P4', 'dw.dim_usuario (SCD2)',  COUNT(*) FROM dw.dim_usuario
        UNION ALL SELECT 'P4', 'dw.fact_resenas',        COUNT(*) FROM dw.fact_resenas
        UNION ALL SELECT 'STG', 'stg.rechazos',          COUNT(*) FROM stg.rechazos;
        """
    )

    ubicaciones = int(df_estado.loc[df_estado["tabla"] == "dw.dim_ubicacion", "filas"].iloc[0])
    espacios = int(df_estado.loc[df_estado["tabla"] == "dw.dim_espacio (SCD2)", "filas"].iloc[0])
    rechazos = int(df_estado.loc[df_estado["tabla"] == "stg.rechazos", "filas"].iloc[0])
    total_dw = int(df_estado.loc[df_estado["parte"] != "STG", "filas"].sum())

    c1, c2, c3, c4 = st.columns(4)
    c1.metric("Ubicaciones limpias (P2)", f"{ubicaciones:,}".replace(",", "."))
    c2.metric("Versiones de espacios (P2)", f"{espacios:,}".replace(",", "."))
    c3.metric("Auditorías en stg.rechazos", f"{rechazos:,}".replace(",", "."))
    c4.metric("Total filas en DW", f"{total_dw:,}".replace(",", "."))

    st.dataframe(df_estado, width="stretch", hide_index=True)

except Exception as e:
    st.error(f"No se pudo conectar a PostgreSQL: {e}")
    st.info(
        "Asegúrate de lanzar Streamlit con tu contraseña de PostgreSQL, por ejemplo:\n"
        "`PGPASSWORD=1234 python -m streamlit run app/Inicio.py`"
    )