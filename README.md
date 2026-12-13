# Neighbor DW – Proyecto II Parcial BD II

## Partes
- Parte 1 (Finanzas): fact_pagos, dim_tiempo, dim_metodo_pago
- Parte 2 (Espacios): dim_espacio (SCD2), dim_ubicacion + esqueleto de la app
- Parte 3 (Demanda): dim_categoria_uso, dim_plan_proteccion, fact_ocupacion
- Parte 4 (Usuarios): dim_usuario (SCD2), fact_resenas

## Cómo recrear la base (en pgAdmin, base `neighbor`)
1. sql/00_setup/setup.sql
2. sql/01_oltp/oltp_ddl.sql
3. python sql/02_datos/generar_datos.py
4. sql/03_dw/dw_ddl.sql
5. sql/etl_run.sql

## Reglas
- Cada uno trabaja SOLO en su carpeta (sql/parteX, su página en app/).
- Siempre `git pull` antes de `git push`.
- Commits desde tu propia cuenta, con prefijo: `[P3] carga dim_plan con fila Sin Plan`
- No cambiar nombres de claves sk_ del contrato (03_dw). Agregar columnas sí.
- Si no está en el repo, no existe.