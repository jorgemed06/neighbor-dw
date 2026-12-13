-- =====================================================================
--  Parte 2 · Paso 4: Simulación de cambios para demostrar SCD Tipo 2
--  Modifica precio_mensual (5 espacios) y capacidad_total (3 espacios)
--  en oltp.espacio. Después de ejecutar esto, volver a correr
--  02_etl_dim_espacio.sql para generar las nuevas versiones en el DW.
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