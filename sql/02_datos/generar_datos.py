"""
02_datos/generar_datos.py · Proyecto Neighbor DW
Llena el esquema "oltp" con datos sintéticos coherentes de Neighbor (2023-01 a 2026-12).

- Semilla fija: los 4 integrantes obtienen EXACTAMENTE los mismos datos.
- Fecha de corte fija (FECHA_CORTE): los datos no cambian según el día en que se ejecute.
- Respeta todas las reglas del OLTP (CHECK, FK, RI-03, RI-13, RI-14, RI-16)...
  ...excepto los ERRORES A PROPÓSITO que cada parte debe limpiar en su ETL (ver resumen al final).

Requisitos:   pip install psycopg2-binary faker
Uso:          python generar_datos.py                      (localhost:5432, base neighbor, usuario postgres)
              python generar_datos.py --user postgres --password 1234 --db neighbor
También lee las variables PGHOST, PGPORT, PGDATABASE, PGUSER y PGPASSWORD.
Se puede volver a ejecutar: vacía las tablas del OLTP antes de cargar.
"""

import argparse
import bisect
import calendar
import getpass
import math
import os
import random
from datetime import date, datetime, time, timedelta

import psycopg2
from psycopg2.extras import execute_values
from faker import Faker

# ----------------------------------------------------------------------------
# Parámetros generales
# ----------------------------------------------------------------------------
SEED = 2026
FECHA_INICIO_NEGOCIO = date(2023, 1, 1)
FECHA_CORTE = date(2026, 12, 10)           # "hoy" para los datos

N_ANFITRIONES = 420
N_ARRENDATARIOS = 2200
N_ADMIN = 5
N_ANFITRIONES_TAMBIEN_ARRENDATARIOS = 60
N_RESERVAS_OBJETIVO = 7000
N_CONVERSACIONES = 3500

COMISION_ESPACIO = 0.15                    # Neighbor cobra 15 % del alquiler; el plan va 100 % a Neighbor

random.seed(SEED)
fake = Faker("en_US")
Faker.seed(SEED)

# Contador de errores sembrados a propósito (para el resumen final)
SUCIOS = {}


def sucio(clave):
    SUCIOS[clave] = SUCIOS.get(clave, 0) + 1


# ----------------------------------------------------------------------------
# Utilidades de fechas
# ----------------------------------------------------------------------------
def add_months(d, n):
    m = d.month - 1 + n
    y = d.year + m // 12
    m = m % 12 + 1
    return date(y, m, min(d.day, calendar.monthrange(y, m)[1]))


def fecha_aleatoria(desde, hasta):
    if hasta <= desde:
        return desde
    return desde + timedelta(days=random.randint(0, (hasta - desde).days))


def ts(d, h_min=0, h_max=23):
    return datetime.combine(d, time(random.randint(h_min, h_max), random.randint(0, 59), random.randint(0, 59)))


def indice_mes(d):
    return (d.year - 2022) * 12 + d.month - 1


def dinero(x):
    return round(x + 1e-9, 2)


# ----------------------------------------------------------------------------
# Catálogos
# ----------------------------------------------------------------------------
# (ciudad, estado, abreviatura, prefijo CP, factor de precio, peso, variantes mal escritas)
CIUDADES = [
    ("Salt Lake City", "Utah", "UT", "841", 1.00, 10, ["salt lake city", "SLC", "Salt Lake City  "]),
    ("Provo", "Utah", "UT", "846", 0.85, 5, ["provo", " Provo"]),
    ("Denver", "Colorado", "CO", "802", 1.10, 6, ["denver", "Denver "]),
    ("Phoenix", "Arizona", "AZ", "850", 0.95, 6, ["phoenix", "PHX"]),
    ("Las Vegas", "Nevada", "NV", "891", 1.00, 5, ["las vegas", "LV"]),
    ("Los Angeles", "California", "CA", "900", 1.45, 7, ["LA", "los angeles", "Los Ángeles"]),
    ("San Diego", "California", "CA", "921", 1.35, 4, ["san diego", "San diego"]),
    ("Seattle", "Washington", "WA", "981", 1.30, 4, ["seattle"]),
    ("Portland", "Oregon", "OR", "972", 1.10, 3, ["portland ", "PDX"]),
    ("Dallas", "Texas", "TX", "752", 1.00, 6, ["dallas"]),
    ("Houston", "Texas", "TX", "770", 0.95, 6, ["houston", "HOU"]),
    ("Austin", "Texas", "TX", "787", 1.15, 4, ["austin"]),
    ("Chicago", "Illinois", "IL", "606", 1.20, 5, ["chicago", "CHI"]),
    ("Atlanta", "Georgia", "GA", "303", 1.00, 5, ["atlanta", "ATL"]),
    ("Miami", "Florida", "FL", "331", 1.30, 4, ["miami"]),
    ("Orlando", "Florida", "FL", "328", 0.95, 3, ["orlando"]),
    ("New York", "New York", "NY", "100", 1.60, 4, ["NYC", "new york", "New York City"]),
    ("Boston", "Massachusetts", "MA", "021", 1.40, 3, ["boston"]),
    ("Nashville", "Tennessee", "TN", "372", 1.00, 3, ["nashville"]),
    ("Charlotte", "North Carolina", "NC", "282", 0.95, 3, ["charlotte"]),
]

CATEGORIAS = ["articulos", "vehiculo", "remolque", "rv_camper", "embarcacion", "sobredimensionado", "flota"]
ID_CAT = {n: i + 1 for i, n in enumerate(CATEGORIAS)}

# (tipo, largo, ancho, alto, es_interior, categorías admitidas, capacidades posibles, tarifa USD por pie² y mes)
TIPOS_ESPACIO = [
    ("Clóset de almacenamiento", (4, 6), (3, 5), (7, 8), True, ["articulos"], [1], 1.60),
    ("Habitación vacía", (10, 14), (10, 12), (8, 9), True, ["articulos"], [1], 0.95),
    ("Sótano", (12, 25), (10, 20), (7, 8), True, ["articulos"], [1, 1, 2], 0.80),
    ("Ático", (10, 20), (8, 15), (5, 7), True, ["articulos"], [1], 0.70),
    ("Bodega", (10, 20), (10, 15), (8, 10), True, ["articulos", "vehiculo"], [1], 0.90),
    ("Garaje", (18, 24), (10, 22), (8, 10), True, ["articulos", "vehiculo", "remolque"], [1, 1, 2], 0.75),
    ("Cochera techada", (18, 30), (10, 30), (9, 12), False, ["vehiculo", "remolque", "embarcacion"], [1, 2, 3], 0.45),
    ("Entrada de vehículos", (18, 40), (10, 20), None, False, ["vehiculo", "remolque"], [1, 1, 2], 0.30),
    ("Terreno baldío", (40, 100), (30, 80), None, False,
     ["rv_camper", "embarcacion", "remolque", "sobredimensionado", "flota"], [2, 3, 4, 6, 8], 0.12),
    ("Estacionamiento comercial", (50, 120), (40, 90), None, False,
     ["vehiculo", "flota", "sobredimensionado", "rv_camper"], [4, 6, 8, 10, 12], 0.10),
]
PESOS_TIPOS = [6, 8, 10, 6, 10, 16, 12, 14, 10, 8]

PLANES = [
    (1, "Protección Básica", "Cubre daños por agua, incendio y robo con fuerza.", 9.00, 2500.00),
    (2, "Protección Estándar", "Cobertura básica más daños accidentales y plagas.", 15.00, 5000.00),
    (3, "Protección Premium", "Cobertura total para bienes de alto valor y vehículos.", 25.00, 10000.00),
]

CONTENIDOS = {
    "articulos": ["Muebles de sala y cajas de mudanza", "Cajas con ropa y libros", "Electrodomésticos y colchón",
                  "Herramientas y equipo de camping", "Decoración de temporada", "Inventario de tienda en línea"],
    "vehiculo": ["Sedán Toyota Camry 2018", "Camioneta Ford F-150", "Auto clásico Mustang 1967",
                 "Motocicleta Harley-Davidson", "SUV Honda CR-V"],
    "remolque": ["Remolque utilitario de 12 pies", "Remolque cerrado de carga", "Remolque para motos"],
    "rv_camper": ["Casa rodante Winnebago de 28 pies", "Camper Airstream", "Autocaravana clase C"],
    "embarcacion": ["Lancha de pesca de 18 pies con remolque", "Moto acuática con remolque", "Velero pequeño"],
    "sobredimensionado": ["Camión de mudanza", "Maquinaria de construcción", "Contenedor de 20 pies"],
    "flota": ["3 furgonetas de reparto", "Flota de 5 autos de alquiler", "2 camiones de carga liviana"],
}

COMENTARIOS = {
    5: ["Excelente espacio, el anfitrión muy atento.", "Todo perfecto, muy seguro y limpio.",
        "Mucho más barato que una bodega tradicional.", "Acceso fácil y buena comunicación."],
    4: ["Buen espacio, algo difícil de encontrar al inicio.", "Muy bien, solo el horario de acceso es corto.",
        "Cumplió con lo esperado."],
    3: ["Correcto, pero el espacio era más pequeño de lo que parecía.", "Regular, el anfitrión tardó en responder."],
    2: ["Hubo humedad en algunas cajas.", "El acceso fue complicado varias veces."],
    1: ["Mala experiencia, no recomiendo.", "El espacio no coincidía con las fotos."],
}

MENSAJES_ARRENDATARIO = ["Hola, ¿el espacio sigue disponible?", "¿Cuál es el horario de acceso?",
                         "¿Puedo guardar mi remolque ahí?", "¿El lugar tiene cámaras de seguridad?",
                         "Perfecto, hago la reserva hoy.", "¿Se puede entrar los fines de semana?"]
MENSAJES_ANFITRION = ["Sí, está disponible desde la próxima semana.", "El acceso es de 7:00 a 19:00.",
                      "Claro, hay espacio suficiente.", "Sí, hay cámaras y portón con candado.",
                      "Te espero, cualquier duda me escribes.", "Sí, también fines de semana."]

RESTRICCIONES = [None, None, "No se permiten materiales inflamables.", "Prohibido guardar alimentos.",
                 "Solo vehículos con matrícula vigente.", "No se permite trabajar en el vehículo dentro del espacio.",
                 "Avisar con 24 horas antes de ingresar."]


# ----------------------------------------------------------------------------
# Generación
# ----------------------------------------------------------------------------
def generar():
    datos = {k: [] for k in ["usuario", "rol", "usuario_rol", "verificacion", "ubicacion", "espacio",
                             "categoria_uso", "espacio_categoria", "foto_espacio", "plan_proteccion",
                             "reserva", "metodo_pago", "pago", "liquidacion", "conversacion", "mensaje", "resena"]}

    # --- ROL, CATEGORIA_USO, PLAN_PROTECCION -------------------------------
    datos["rol"] = [(1, "arrendatario", "Busca espacios, reserva y paga"),
                    (2, "anfitrion", "Publica y gestiona espacios"),
                    (3, "administrador", "Aprueba verificaciones y modera publicaciones")]
    datos["categoria_uso"] = [(ID_CAT[n], n) for n in CATEGORIAS]
    datos["plan_proteccion"] = PLANES

    # --- USUARIO ---------------------------------------------------------------
    correos = set()
    usuarios = {}          # id -> dict
    id_u = 0

    def nuevo_usuario(rol_principal, desde, hasta, prob_empresa, sesgo_reciente):
        nonlocal id_u
        id_u += 1
        t = random.random() ** sesgo_reciente
        registro = desde + timedelta(days=int(t * (hasta - desde).days))
        es_empresa = random.random() < prob_empresa
        if es_empresa:
            razon = fake.company() + random.choice([" LLC", " Storage LLC", " Parking Inc.", " Holdings"])
            nombres = apellidos = None
            base = razon.split()[0].lower().strip(",.")
        else:
            razon = None
            nombres = fake.first_name() + (" " + fake.first_name() if random.random() < 0.3 else "")
            apellidos = fake.last_name() + (" " + fake.last_name() if random.random() < 0.3 else "")
            base = f"{nombres.split()[0]}.{apellidos.split()[0]}".lower()
            if random.random() < 0.03:                       # P4: nombres con formato sucio
                nombres = "  " + nombres.lower() + " "
                sucio("P4 · nombres con espacios/minúsculas")
        correo = f"{base}@{fake.free_email_domain()}"
        n = 1
        while correo in correos:
            n += 1
            correo = f"{base}{n}@{fake.free_email_domain()}"
        correos.add(correo)
        estado = random.choices(["activa", "suspendida", "cerrada"], [92, 5, 3])[0]
        u = dict(id=id_u, tipo="empresa" if es_empresa else "individual", nombres=nombres, apellidos=apellidos,
                 razon=razon, correo=correo, telefono="+1 " + fake.numerify("### ### ####"),
                 registro=ts(registro.date() if isinstance(registro, datetime) else registro, 7, 22),
                 estado=estado, roles={rol_principal}, calidad=random.gauss(0, 1))
        usuarios[id_u] = u
        return u

    anfitriones = [nuevo_usuario(2, date(2022, 1, 1), date(2025, 6, 30), 0.10, 1.4) for _ in range(N_ANFITRIONES)]
    arrendatarios = [nuevo_usuario(1, date(2022, 6, 1), date(2026, 11, 20), 0.03, 0.75) for _ in range(N_ARRENDATARIOS)]
    admins = [nuevo_usuario(3, date(2022, 1, 1), date(2022, 3, 1), 0.0, 1.0) for _ in range(N_ADMIN)]
    for a in random.sample(anfitriones, N_ANFITRIONES_TAMBIEN_ARRENDATARIOS):
        a["roles"].add(1)
        arrendatarios.append(a)

    # P4: usuarios sin ningún rol
    sin_rol = [nuevo_usuario(1, date(2023, 1, 1), date(2026, 6, 1), 0.0, 1.0) for _ in range(20)]
    for u in sin_rol:
        u["roles"] = set()
        sucio("P4 · usuarios sin rol")

    # P4: correos duplicados que solo cambian en mayúsculas (la UNIQUE de PostgreSQL distingue mayúsculas)
    for original in random.sample(arrendatarios[:N_ARRENDATARIOS], 15):
        dup = nuevo_usuario(1, original["registro"].date(), date(2026, 11, 20), 0.0, 1.0)
        dup.update(tipo=original["tipo"], nombres=original["nombres"], apellidos=original["apellidos"],
                   razon=original["razon"], correo=original["correo"].capitalize(),
                   telefono=original["telefono"])
        correos.add(dup["correo"])
        arrendatarios.append(dup)
        sucio("P4 · correo duplicado (mayúsculas)")

    for u in usuarios.values():
        datos["usuario"].append((u["id"], u["tipo"], u["nombres"], u["apellidos"], u["razon"], u["correo"],
                                 u["telefono"], u["registro"], u["estado"]))
        for r in sorted(u["roles"]):
            datos["usuario_rol"].append((u["id"], r))

    # --- VERIFICACION ----------------------------------------------------------
    id_v = 0

    def verificar(u, tipo, prob_aprobada, prob_rechazo_previo):
        nonlocal id_v
        reg = u["registro"]
        f = reg + timedelta(minutes=random.randint(5, 60 * 24 * 20))
        if f.date() > FECHA_CORTE or random.random() > prob_aprobada:
            id_v += 1
            datos["verificacion"].append((id_v, u["id"], tipo, "pendiente", None))
            return
        if random.random() < prob_rechazo_previo:               # P4: varias verificaciones del mismo tipo
            id_v += 1
            datos["verificacion"].append((id_v, u["id"], tipo, "rechazada", f))
            f = f + timedelta(days=random.randint(1, 45))
            sucio("P4 · verificación repetida (rechazada → aprobada)")
            if f.date() > FECHA_CORTE:
                return
        id_v += 1
        datos["verificacion"].append((id_v, u["id"], tipo, "aprobada", f))

    for u in usuarios.values():
        es_anf = 2 in u["roles"]
        verificar(u, "correo", 0.97, 0.0)
        verificar(u, "telefono", 0.88, 0.05)
        if es_anf:
            verificar(u, "identidad", 0.95, 0.08)
        elif random.random() < 0.35:
            verificar(u, "identidad", 0.85, 0.05)

    # --- UBICACION -------------------------------------------------------------
    pesos_ciudad = [c[5] for c in CIUDADES]
    ubicaciones = []
    id_ub = 0
    for a in anfitriones:
        for _ in range(random.choices([1, 2, 3], [85, 12, 3])[0]):
            id_ub += 1
            c = random.choices(CIUDADES, pesos_ciudad)[0]
            ciudad, region, pais, cp = c[0], c[1], "Estados Unidos", c[3] + fake.numerify("##")
            if random.random() < 0.10:
                ciudad = random.choice(c[6]); sucio("P2 · ciudad mal escrita")
            if random.random() < 0.08:
                region = c[2]; sucio("P2 · región abreviada")
            if random.random() < 0.03:
                pais = random.choice(["USA", "EE.UU.", "estados unidos"]); sucio("P2 · país con otro formato")
            if random.random() < 0.06:
                cp = None; sucio("P2 · código postal nulo")
            ubicaciones.append(dict(id=id_ub, host=a, factor=c[4], ciudad_limpia=c[0]))
            datos["ubicacion"].append((id_ub, a["id"], fake.street_address(), ciudad, region, pais, cp))

    # --- ESPACIO, ESPACIO_CATEGORIA, FOTO_ESPACIO -------------------------------
    espacios = []
    id_e = id_f = 0
    for ub in ubicaciones:
        for _ in range(random.choices([1, 2, 3, 4], [50, 28, 14, 8])[0]):
            id_e += 1
            t = random.choices(TIPOS_ESPACIO, PESOS_TIPOS)[0]
            nombre, rl, ra, rh, interior, cats, caps, tarifa = t
            largo = random.randint(rl[0] * 2, rl[1] * 2) / 2
            ancho = random.randint(ra[0] * 2, ra[1] * 2) / 2
            alto = random.randint(rh[0] * 2, rh[1] * 2) / 2 if rh else None
            cap = random.choice(caps)
            clima = interior and random.random() < 0.35
            area_cupo = largo * ancho / cap
            precio = area_cupo * tarifa * ub["factor"] * (1.25 if clima else 1.0) * random.uniform(0.85, 1.15)
            precio = float(max(35, round(precio)))
            estado = random.choices(["publicado", "pausado", "borrador", "eliminado"], [78, 8, 6, 8])[0]
            acceso = random.choices([(time(0, 0), time(23, 59)), (time(6, 0), time(22, 0)),
                                     (time(8, 0), time(20, 0)), (time(7, 0), time(19, 0))], [40, 25, 20, 15])[0]
            adj = random.choice(["Amplio", "Seguro", "Céntrico", "Económico", "Techado", "Limpio"])
            titulo = f"{nombre} {adj.lower()} en {ub['ciudad_limpia']}"
            descripcion = f"{nombre} de {largo:g}x{ancho:g} pies. " + random.choice(
                ["Acceso con código.", "Zona residencial tranquila.", "Cerca de la autopista.",
                 "Iluminación nocturna.", "Portón eléctrico."])
            admitidas = sorted(random.sample(cats, random.randint(1, len(cats))), key=lambda x: ID_CAT[x])
            esp = dict(id=id_e, ub=ub, host=ub["host"], cap=cap, precio=precio, estado=estado,
                       cats=admitidas, clima=clima)
            espacios.append(esp)
            datos["espacio"].append((id_e, ub["id"], titulo[:120], descripcion, largo, ancho, alto, cap, precio,
                                     interior, clima, acceso[0], acceso[1], random.choice(RESTRICCIONES), estado))
            for ccat in admitidas:
                datos["espacio_categoria"].append((id_e, ID_CAT[ccat]))
            n_fotos = random.randint(0, 2) if estado == "borrador" else random.randint(2, 6)
            sin_principal = estado == "publicado" and random.random() < 0.02
            if sin_principal:
                sucio("P2 · espacio publicado sin foto principal")
            for k in range(n_fotos):
                id_f += 1
                principal = (k == 0) and estado != "borrador" and not sin_principal
                datos["foto_espacio"].append((id_f, id_e, f"https://cdn.neighbor.com/espacios/{id_e}/foto_{k + 1}.jpg",
                                              principal))

    # --- METODO_PAGO (cada arrendatario tiene 1 o 2) ---------------------------
    metodos_de = {}
    id_m = 0
    for u in arrendatarios:
        metodos_de[u["id"]] = []
        for _ in range(random.choices([1, 2], [75, 25])[0]):
            id_m += 1
            if random.random() < 0.85:
                marca = random.choices(["Visa", "Mastercard", "American Express", "Discover"], [50, 30, 12, 8])[0]
                venc = date(random.randint(2026, 2031), random.randint(1, 12), 1)
                fila = (id_m, u["id"], "tarjeta", f"tok_{fake.unique.hexify('^' * 24)}",
                        fake.numerify("####"), marca, venc)
            else:
                fila = (id_m, u["id"], "cuenta_bancaria", f"ba_{fake.unique.hexify('^' * 24)}",
                        fake.numerify("####"), None, None)
            datos["metodo_pago"].append(fila)
            metodos_de[u["id"]].append(id_m)

    # --- RESERVA + PAGO + LIQUIDACION + RESENA --------------------------------
    arr_ordenados = sorted(arrendatarios, key=lambda u: u["registro"])
    arr_fechas = [u["registro"] for u in arr_ordenados]
    reservables = [e for e in espacios if e["estado"] != "borrador"]
    pesos_res = [6 if e["estado"] == "publicado" else 2 for e in reservables]
    ocupacion = {}                     # (id_espacio, índice de mes) -> cupos ocupados
    estacionalidad = [0.80, 0.80, 0.90, 1.00, 1.20, 1.30, 1.30, 1.20, 1.00, 0.90, 0.85, 0.80]
    duraciones = [1, 2, 3, 4, 5, 6, 8, 10, 12, 18, 24]
    pesos_dur = [15, 12, 12, 8, 6, 10, 6, 5, 10, 7, 9]
    dias_rango = (FECHA_CORTE - FECHA_INICIO_NEGOCIO).days

    id_r = id_p = id_l = id_rs = 0
    intentos = 0
    while id_r < N_RESERVAS_OBJETIVO and intentos < N_RESERVAS_OBJETIVO * 6:
        intentos += 1
        creacion_d = FECHA_INICIO_NEGOCIO + timedelta(days=int((random.random() ** 0.7) * dias_rango))
        if random.random() > estacionalidad[creacion_d.month - 1] / 1.3:
            continue
        creacion = ts(creacion_d, 6, 23)
        k = bisect.bisect_left(arr_fechas, creacion)
        if k == 0:
            continue
        esp = random.choices(reservables, pesos_res)[0]
        if esp["host"]["registro"] > creacion:
            continue
        renter = arr_ordenados[random.randrange(k)]
        if renter["id"] == esp["host"]["id"]:
            continue
        cat = random.choice(esp["cats"])
        cupos = 1 if esp["cap"] == 1 else random.choices(range(1, min(3, esp["cap"]) + 1), [70, 20, 10][:min(3, esp["cap"])])[0]
        dur = random.choices(duraciones, pesos_dur)[0]
        inicio = creacion_d + timedelta(days=random.randint(0, 14))
        fin_prev = add_months(inicio, dur)               # fin si se cumple toda la duración (exclusivo)

        # Estado y fecha de cancelación
        fecha_cancel = None
        if inicio > FECHA_CORTE or (creacion_d > FECHA_CORTE - timedelta(days=20) and random.random() < 0.25):
            estado = "pendiente"
        elif fin_prev <= FECHA_CORTE:
            if random.random() < 0.22:
                estado = "cancelada"
                fecha_cancel = fecha_aleatoria(creacion_d, fin_prev - timedelta(days=1))
            else:
                estado = "finalizada"
        else:
            if random.random() < 0.10:
                estado = "cancelada"
                fecha_cancel = fecha_aleatoria(inicio, FECHA_CORTE)
            else:
                estado = "activa"

        # Meses realmente cobrados
        if estado == "pendiente":
            n_meses = 0
        elif estado == "finalizada":
            n_meses = dur
        elif estado == "cancelada":
            n_meses = sum(1 for m in range(dur) if add_months(inicio, m) <= fecha_cancel)
        else:
            n_meses = sum(1 for m in range(dur + 60) if add_months(inicio, m) <= FECHA_CORTE)

        # RI-03: control de capacidad por mes (con 1.2 % de sobrecupos a propósito para la Parte 3)
        meses_ocupados = [indice_mes(add_months(inicio, m)) for m in range(n_meses)]
        excede = any(ocupacion.get((esp["id"], mi), 0) + cupos > esp["cap"] for mi in meses_ocupados)
        if excede:
            if random.random() < 0.012:
                sucio("P3 · reserva que supera la capacidad (RI-03)")
            else:
                continue
        for mi in meses_ocupados:
            ocupacion[(esp["id"], mi)] = ocupacion.get((esp["id"], mi), 0) + cupos

        # Precio acordado: el precio actual "descontado" por inflación (las reservas antiguas pagaban menos)
        anios_atras = (FECHA_CORTE - creacion_d).days / 365
        precio_acordado = float(max(30, round(esp["precio"] / (1.05 ** anios_atras) * random.uniform(0.95, 1.03))))

        plan = None
        if random.random() < 0.58:
            plan = random.choices(PLANES, [50, 35, 15])[0]

        # P3: cancelación registrada antes de crear la reserva (imposible)
        if estado == "cancelada" and random.random() < 0.006:
            fecha_cancel = creacion_d - timedelta(days=random.randint(3, 30))
            sucio("P3 · fecha_cancelacion anterior a fecha_creacion")

        id_r += 1
        datos["reserva"].append((id_r, renter["id"], esp["id"], ID_CAT[cat], plan[0] if plan else None, inicio,
                                 fecha_cancel, cupos, random.choice(CONTENIDOS[cat]), precio_acordado, estado,
                                 creacion))

        # Pagos mensuales
        metodo_principal = metodos_de[renter["id"]][0]
        exitosos = 0
        for m in range(n_meses):
            pi = add_months(inicio, m)
            pf = add_months(inicio, m + 1) - timedelta(days=1)
            monto_esp = precio_acordado * cupos
            costo_plan = plan[3] if plan else 0.0
            total = dinero(monto_esp + costo_plan)
            comision = dinero(monto_esp * COMISION_ESPACIO + costo_plan)
            metodo = metodo_principal if random.random() < 0.9 else random.choice(metodos_de[renter["id"]])
            moneda = "USD"
            if random.random() < 0.01:
                moneda = "usd"; sucio("P1 · moneda en minúsculas")
            cobro = ts(pi, 0, 23)

            r = random.random()
            intentos_pago = []
            if r < 0.05:                                   # fallido, y casi siempre se reintenta
                intentos_pago.append(("fallido", cobro))
                if random.random() < 0.85:
                    intentos_pago.append(("exitoso", cobro + timedelta(days=random.randint(2, 5))))
            elif r < 0.07:
                intentos_pago.append(("reembolsado", cobro))
            else:
                intentos_pago.append(("exitoso", cobro))

            for estado_pago, f_cobro in intentos_pago:
                if f_cobro.date() > FECHA_CORTE:
                    continue
                id_p += 1
                datos["pago"].append((id_p, id_r, metodo, f_cobro, pi, pf, total, comision, estado_pago, moneda))
                if estado_pago == "fallido":
                    sucio("P1 · pagos fallidos (no borrar, marcar)")
                if estado_pago == "reembolsado":
                    sucio("P1 · pagos reembolsados (restar de ingresos)")
                if estado_pago == "exitoso":
                    exitosos += 1
                    # Liquidación al anfitrión (RI-14: el beneficiario es el anfitrión del espacio)
                    id_l += 1
                    f_liq = f_cobro + timedelta(days=random.randint(2, 7))
                    if f_liq.date() > FECHA_CORTE:
                        liq = (id_l, id_p, esp["host"]["id"], dinero(total - comision), None, "pendiente",
                               random.random() < 0.25)
                    elif random.random() < 0.015:
                        liq = (id_l, id_p, esp["host"]["id"], dinero(total - comision), None, "fallida",
                               random.random() < 0.25)
                    else:
                        liq = (id_l, id_p, esp["host"]["id"], dinero(total - comision), f_liq, "pagada",
                               random.random() < 0.25)
                    datos["liquidacion"].append(liq)
                    # P1: cobro duplicado (mismo periodo, mismo monto, segundos después)
                    if random.random() < 0.003:
                        id_p += 1
                        datos["pago"].append((id_p, id_r, metodo, f_cobro + timedelta(seconds=random.randint(1, 50)),
                                              pi, pf, total, comision, "exitoso", moneda))
                        sucio("P1 · pago duplicado")

        # Reseña (RI-16: solo reservas activas o finalizadas)
        if estado in ("activa", "finalizada") and exitosos >= 1 and random.random() < 0.5:
            fin_real = min(add_months(inicio, n_meses), FECHA_CORTE)
            f_res = fecha_aleatoria(inicio + timedelta(days=20), fin_real)
            if f_res <= FECHA_CORTE:
                calif = int(min(5, max(1, round(random.gauss(4.35 + 0.45 * esp["host"]["calidad"], 0.75)))))
                comentario = random.choice(COMENTARIOS[calif]) if random.random() < 0.7 else None
                id_rs += 1
                datos["resena"].append((id_rs, id_r, calif, comentario, ts(f_res, 8, 23)))

    # --- CONVERSACION y MENSAJE -------------------------------------------------
    id_c = id_msg = 0
    while id_c < N_CONVERSACIONES:
        esp = random.choice(reservables)
        f = ts(fecha_aleatoria(FECHA_INICIO_NEGOCIO, FECHA_CORTE - timedelta(days=1)), 7, 22)
        k = bisect.bisect_left(arr_fechas, f)
        if k == 0 or esp["host"]["registro"] > f:
            continue
        renter = arr_ordenados[random.randrange(k)]
        if renter["id"] == esp["host"]["id"]:
            continue
        id_c += 1
        datos["conversacion"].append((id_c, esp["id"], renter["id"], f,
                                      "cerrada" if random.random() < 0.7 else "abierta"))
        n = random.randint(2, 7)
        for i in range(n):
            id_msg += 1
            f = f + timedelta(minutes=random.randint(3, 60 * 18))
            if i % 2 == 0:
                autor, texto = renter["id"], random.choice(MENSAJES_ARRENDATARIO)
            else:
                autor, texto = esp["host"]["id"], random.choice(MENSAJES_ANFITRION)
            datos["mensaje"].append((id_msg, id_c, autor, texto, f, not (i == n - 1 and random.random() < 0.3)))

    return datos


# ----------------------------------------------------------------------------
# Carga en PostgreSQL
# ----------------------------------------------------------------------------
ORDEN_CARGA = [
    ("usuario", "id_usuario, tipo_persona, nombres, apellidos, razon_social, correo, telefono, fecha_registro, estado_cuenta", "id_usuario"),
    ("rol", "id_rol, nombre_rol, descripcion", "id_rol"),
    ("usuario_rol", "id_usuario, id_rol", None),
    ("verificacion", "id_verificacion, id_usuario, tipo, estado, fecha_verificacion", "id_verificacion"),
    ("ubicacion", "id_ubicacion, id_usuario, direccion, ciudad, region, pais, codigo_postal", "id_ubicacion"),
    ("espacio", "id_espacio, id_ubicacion, titulo, descripcion, largo, ancho, alto, capacidad_total, precio_mensual, "
                "es_interior, es_climatizado, hora_acceso_inicio, hora_acceso_fin, restricciones, estado_publicacion", "id_espacio"),
    ("categoria_uso", "id_categoria, nombre", "id_categoria"),
    ("espacio_categoria", "id_espacio, id_categoria", None),
    ("foto_espacio", "id_foto, id_espacio, url_imagen, es_principal", "id_foto"),
    ("plan_proteccion", "id_plan, nombre, descripcion, costo_mensual, cobertura_maxima", "id_plan"),
    ("reserva", "id_reserva, id_usuario, id_espacio, id_categoria, id_plan, fecha_inicio, fecha_cancelacion, "
                "cantidad_cupos, descripcion_contenido, precio_mensual_acordado, estado, fecha_creacion", "id_reserva"),
    ("metodo_pago", "id_metodo, id_usuario, tipo, token_pasarela, ultimos_cuatro, marca, fecha_vencimiento", "id_metodo"),
    ("pago", "id_pago, id_reserva, id_metodo, fecha_cobro, periodo_inicio, periodo_fin, monto_total, "
             "comision_plataforma, estado_pago, moneda", "id_pago"),
    ("liquidacion", "id_liquidacion, id_pago, id_usuario, monto, fecha_liquidacion, estado, es_garantizada", "id_liquidacion"),
    ("conversacion", "id_conversacion, id_espacio, id_usuario, fecha_creacion, estado", "id_conversacion"),
    ("mensaje", "id_mensaje, id_conversacion, id_usuario, contenido, fecha_envio, leido", "id_mensaje"),
    ("resena", "id_resena, id_reserva, calificacion, comentario, fecha_resena", "id_resena"),
]


def cargar(conn, datos):
    with conn.cursor() as cur:
        tablas = ", ".join(f"oltp.{t}" for t, _, _ in ORDEN_CARGA)
        cur.execute(f"TRUNCATE {tablas} RESTART IDENTITY CASCADE")
        for tabla, columnas, col_id in ORDEN_CARGA:
            execute_values(cur, f"INSERT INTO oltp.{tabla} ({columnas}) VALUES %s", datos[tabla], page_size=2000)
            if col_id:
                cur.execute(f"SELECT setval(pg_get_serial_sequence('oltp.{tabla}', '{col_id}'), "
                            f"(SELECT COALESCE(MAX({col_id}), 0) + 1 FROM oltp.{tabla}), false)")
            print(f"  oltp.{tabla:<18} {len(datos[tabla]):>7,} filas")
    conn.commit()


def main():
    p = argparse.ArgumentParser(description="Genera los datos del OLTP de Neighbor")
    p.add_argument("--host", default=os.getenv("PGHOST", "localhost"))
    p.add_argument("--port", default=os.getenv("PGPORT", "5432"))
    p.add_argument("--db", default=os.getenv("PGDATABASE", "neighbor"))
    p.add_argument("--user", default=os.getenv("PGUSER", "postgres"))
    p.add_argument("--password", default=os.getenv("PGPASSWORD"))
    a = p.parse_args()
    password = a.password if a.password is not None else getpass.getpass(f"Contraseña de PostgreSQL para {a.user}: ")

    print("Generando datos (semilla fija %d, fecha de corte %s)..." % (SEED, FECHA_CORTE))
    datos = generar()
    print("Cargando en PostgreSQL...")
    conn = psycopg2.connect(host=a.host, port=a.port, dbname=a.db, user=a.user, password=password)
    try:
        cargar(conn, datos)
    finally:
        conn.close()

    print("\nErrores sembrados A PROPÓSITO para que cada parte los limpie en su ETL:")
    for k in sorted(SUCIOS):
        print(f"  {k:<55} {SUCIOS[k]:>6,}")
    print("\nListo.")


if __name__ == "__main__":
    main()
