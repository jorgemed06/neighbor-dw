-- =====================================================================
--  Parte 2 · Paso 4: Simulación de cambios para demostrar SCD Tipo 2
--  Modifica precio_mensual (5 espacios) y capacidad_total (3 espacios)
--  en oltp.espacio y vuelve a ejecutar el ETL de dim_espacio para generar
--  las nuevas versiones en el DW.
-- =====================================================================

-- 1. Subir precio_mensual en +15% a los primeros 5 espacios
UPDATE oltp.espacio
SET precio_mensual = ROUND(precio_mensual * 1.15, 2)
WHERE id_espacio IN (
    SELECT id_espacio FROM oltp.espacio ORDER BY id_espacio LIMIT 5
);

-- 2. Aumentar capacidad_total en +1 a los siguientes 3 espacios
UPDATE oltp.espacio
SET capacidad_total = capacidad_total + 1
WHERE id_espacio IN (
    SELECT id_espacio FROM oltp.espacio ORDER BY id_espacio LIMIT 3 OFFSET 5
);

-- Mostrar los 8 espacios modificados en OLTP
SELECT id_espacio, titulo, precio_mensual, capacidad_total
FROM oltp.espacio
ORDER BY id_espacio
LIMIT 8;

-- Volver a ejecutar el ETL: crea las nuevas versiones (SCD tipo 2)
CALL stg.cargar_dim_espacio();

-- Historial de los espacios modificados (2 versiones cada uno)
SELECT id_espacio, precio_mensual, capacidad_total, fecha_inicio, fecha_fin, es_actual
FROM dw.dim_espacio
WHERE id_espacio IN (SELECT id_espacio FROM dw.dim_espacio GROUP BY id_espacio HAVING COUNT(*) > 1)
ORDER BY id_espacio, fecha_inicio;
