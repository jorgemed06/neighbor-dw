"""
app/db.py · Conexión compartida a PostgreSQL para el dashboard de Neighbor.
Usa st.secrets["postgres"] si existe (.streamlit/secrets.toml) o variables de entorno
PGHOST, PGPORT, PGDATABASE, PGUSER y PGPASSWORD.
"""

import os
from decimal import Decimal

import pandas as pd
import psycopg2
import streamlit as st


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


def consultar(sql: str, params=None) -> pd.DataFrame:
    """Ejecuta una consulta parametrizada y convierte Decimal a float para Plotly."""
    conn = obtener_conexion()
    if conn.closed:
        st.cache_resource.clear()
        conn = obtener_conexion()

    with conn.cursor() as cur:
        cur.execute(sql, params)
        columnas = [c.name for c in cur.description]
        filas = cur.fetchall()

    filas_limpias = [
        tuple(float(v) if isinstance(v, Decimal) else v for v in fila)
        for fila in filas
    ]
    return pd.DataFrame(filas_limpias, columns=columnas)