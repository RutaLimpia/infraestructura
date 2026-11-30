# RutaLimpia - Infraestructura

Documentación de arquitectura y despliegue del caso RutaLimpia, en AWS y con Docker Swarm.

## Tabla de contenido

- [Contenido](#contenido)
- [Repositorios del sistema](#repositorios-del-sistema)
- [Docker Swarm](#docker-swarm)
  - [Diagrama del stack](#diagrama-del-stack)
  - [Requisitos](#requisitos)
  - [Puertos](#puertos)
  - [Inicio rápido local](#inicio-rápido-local)
  - [1. Iniciar el manager](#1-iniciar-el-manager)
  - [2. Añadir nodos worker](#2-añadir-nodos-worker)
  - [3. Añadir nodos manager](#3-añadir-nodos-manager)
  - [4. Crear los secrets](#4-crear-los-secrets)
  - [5. Construir y subir imágenes](#5-construir-y-subir-imágenes)
  - [6. Desplegar](#6-desplegar)
  - [7. Ver el estado](#7-ver-el-estado)
  - [8. Escalar réplicas](#8-escalar-réplicas)
  - [9. Actualizar y revertir](#9-actualizar-y-revertir)
  - [10. Eliminar](#10-eliminar)
  - [Uso en AWS](#uso-en-aws)
  - [Decisiones técnicas](#decisiones-técnicas)
  - [Problemas frecuentes](#problemas-frecuentes)

## Contenido

| Archivo | Descripción |
|---|---|
| `Guia_Despliegue_AWS_RutaLimpia.md` | Guía paso a paso para desplegar en AWS: red, RDS, SQS, ECR, ECS, ALB interno, Lambdas, API Gateway, secretos y pruebas de humo. |
| `Solucion_Caso02_RutaLimpia_v2.drawio` | Diagrama de arquitectura. Se abre en [draw.io](https://app.diagrams.net). |
| `Ficha_Guia_1_3_2_RutaLimpia.md` | Fichas de alcance, responsabilidades e interacciones de cada microservicio. |
| `swarm/docker-compose.yml` | Stack de Docker Swarm con los 4 microservicios. |
| `swarm/docker-compose.mysql.yml` | MySQL para el entorno local. En AWS no se usa (RDS). |
| `swarm/scripts/` | Scripts para iniciar el clúster, crear secrets, construir, desplegar, escalar, ver estado y eliminar. |

## Repositorios del sistema

| Repositorio | Componente |
|---|---|
| [ms-autenticacion](https://github.com/RutaLimpia/ms-autenticacion) | Usuarios, JWT y Lambda authorizer |
| [ms-solicitudes](https://github.com/RutaLimpia/ms-solicitudes) | Solicitudes de retiro y publicación en SQS |
| [ms-flota](https://github.com/RutaLimpia/ms-flota) | Camiones y reserva atómica |
| [ms-rutas](https://github.com/RutaLimpia/ms-rutas) | Hojas de ruta y resultado de paradas |
| [ms-asignacion](https://github.com/RutaLimpia/ms-asignacion) | Lambda que asigna camiones desde SQS |

Todas las APIs usan el prefijo de versión `/v1`.

## Docker Swarm

Despliegue de los 4 microservicios en un clúster Docker Swarm. El mismo `docker-compose.yml` sirve para un solo nodo (Docker Desktop) y para varios nodos en AWS: solo cambian las variables de entorno.

| Entorno | Archivos | Imágenes | Base de datos |
|---|---|---|---|
| Local | `docker-compose.yml` + `docker-compose.mysql.yml` | locales `rutalimpia/<servicio>:1.0` | contenedor MySQL 8.4 |
| AWS | `docker-compose.yml` | Amazon ECR | Amazon RDS |

### Diagrama del stack

```
                      Clientes / ALB
                            │
          :8081        :8082│        :8083        :8084
 ┌──────────┴────────────┴────────────┴────────────┴──────────┐
 │       Routing mesh (ingress): todos los nodos escuchan     │
 └──────────┬────────────┬────────────┬────────────┬──────────┘
            ▼            ▼            ▼            ▼
     autenticacion  solicitudes     flota        rutas
       1 réplica    2 réplicas    1 réplica    2 réplicas
            │         ▲  │            │          │ │
            │         └──┼────────────┼──────────┘ │   rutas → http://solicitudes:8082
 ═══════════╧════════════╧════════════╧════════════╧═══  red overlay "backend"
                              │
              local ──────────┴────────── AWS
        mysql (1 réplica, manager,     Amazon RDS
        volumen mysql_datos,           (DB_HOST=<endpoint>)
        sin puertos publicados)

 Secrets                          Montado en                  Quién lo recibe
 rutalimpia_db_password    →  /run/secrets/db_password    los 4 servicios (y mysql local)
 rutalimpia_jwt_secret     →  /run/secrets/JWT_SECRET     solo autenticacion
```

Cada tarea de aplicación tiene límite de 1 CPU y 512 MB, y reserva de 0,25 CPU y 256 MB.

### Requisitos

- Docker Engine o Docker Desktop (con `docker compose` en la máquina que construye las imágenes).
- Bash. En Windows, usa **Git Bash**.
- Local: al menos **6 GB** de memoria asignada a Docker (`docker info`).
- Para construir: los repositorios `ms-autenticacion`, `ms-solicitudes`, `ms-flota` y `ms-rutas` clonados **junto a** este repositorio.

```
carpeta/
├── infraestructura/     ← este repositorio
├── ms-autenticacion/
├── ms-solicitudes/
├── ms-flota/
└── ms-rutas/
```

Para desplegar en un manager de AWS basta este repositorio: Swarm descarga las imágenes desde ECR.

### Puertos

Entre los nodos del clúster:

| Puerto | Protocolo | Uso |
|---|---|---|
| 2377 | TCP | Administración del clúster (join y comunicación con managers) |
| 7946 | TCP y UDP | Descubrimiento y comunicación entre nodos |
| 4789 | UDP | Tráfico de la red overlay (VXLAN) |

Hacia los servicios (routing mesh): **8081** autenticacion, **8082** solicitudes, **8083** flota, **8084** rutas.

Los puertos 2377, 7946 y 4789 se abren **solo entre los nodos**, nunca a internet.

### Inicio rápido local

Todos los comandos con `scripts/` de esta guía se ejecutan desde la carpeta `swarm/`.

```bash
cd swarm
bash scripts/01-iniciar-manager.sh
bash scripts/03-crear-secrets.sh
bash scripts/04-construir-imagenes.sh
bash scripts/05-desplegar.sh --con-mysql
curl http://localhost:8082/actuator/health
```

El primer despliegue tarda unos 3 minutos. Es normal ver una tarea fallida por servicio: Spring arranca antes de que MySQL esté listo y Swarm lo reintenta.

Si hay contenedores sueltos usando los puertos 8081 a 8084, detenlos antes.

### 1. Iniciar el manager

En el nodo que será el primer manager:

```bash
bash scripts/01-iniciar-manager.sh                               # un solo nodo
bash scripts/01-iniciar-manager.sh --advertise-addr 10.0.1.10    # varios nodos: IP privada del manager
```

El script no falla si el nodo ya está en un swarm. Al final muestra los comandos para sumar nodos.

### 2. Añadir nodos WORKER

Los workers ejecutan tareas; no toman decisiones sobre el clúster.

1. En el nodo nuevo, instala e inicia Docker. En Amazon Linux 2023:
   ```bash
   sudo dnf install -y docker
   sudo systemctl enable --now docker
   sudo usermod -aG docker ec2-user      # cierra y vuelve a abrir la sesión
   ```
2. Verifica que los [puertos](#puertos) estén abiertos entre el nodo nuevo y los demás.
3. En un **manager**, obtén el comando:
   ```bash
   bash scripts/02-tokens-union.sh       # o: docker swarm join-token worker
   ```
4. En el **nodo nuevo**, ejecuta el comando de worker:
   ```bash
   docker swarm join --token <token-worker> <ip-del-manager>:2377
   ```
5. En un manager, comprueba que aparece como `Ready`:
   ```bash
   docker node ls
   ```

Swarm no mueve tareas que ya están corriendo hacia un nodo nuevo. Para repartirlas: `docker service update --force rutalimpia_<servicio>`.

Para retirar un nodo: `docker node update --availability drain <nodo>` (manager), `docker swarm leave` (en el nodo) y `docker node rm <nodo>` (manager).

### 3. Añadir nodos MANAGER

1. Prepara el nodo igual que un worker (pasos 1 y 2).
2. En un manager: `docker swarm join-token manager` (o `bash scripts/02-tokens-union.sh`).
3. En el nodo nuevo, ejecuta el comando de **manager**.
4. En `docker node ls`, la columna `MANAGER STATUS` debe decir `Reachable` (uno solo es `Leader`).

También se puede promover un worker existente: `docker node promote <nodo>`. Para quitar un manager, primero `docker node demote <nodo>`.

**Por qué un número impar de managers.** Los managers guardan el estado del clúster con el consenso **Raft**: cualquier cambio necesita la aprobación de la mayoría (quórum = ⌊N/2⌋ + 1).

| Managers | Quórum | Managers que pueden fallar |
|---|---|---|
| 1 | 1 | 0 |
| 2 | 2 | 0 |
| 3 | 2 | 1 |
| 4 | 3 | 1 |
| 5 | 3 | 2 |
| 7 | 4 | 3 |

Un número par no mejora la tolerancia a fallos respecto del impar anterior y agrega un nodo más que coordinar. Se recomiendan **3** (o 5), en zonas de disponibilidad distintas; no más de 7. Si se pierde el quórum, las tareas siguen corriendo, pero no se puede desplegar, escalar ni reemplazar tareas.

Los tokens de unión son secretos: quien tenga el de manager controla el clúster. Si se filtran: `docker swarm join-token --rotate manager` (o `worker`).

### 4. Crear los secrets

En un manager:

```bash
bash scripts/03-crear-secrets.sh                  # local: genera valores aleatorios
```

Con valores propios (necesario en AWS), sin dejarlos en el historial de la terminal:

```bash
read -rs DB_PASSWORD && export DB_PASSWORD        # contraseña de RDS
read -rs JWT_SECRET  && export JWT_SECRET         # 32 bytes como mínimo
bash scripts/03-crear-secrets.sh
unset DB_PASSWORD JWT_SECRET
```

Los secrets no se modifican: si ya existen, el script los conserva. Nunca imprime sus valores y ninguno se guarda en el repositorio.

### 5. Construir y subir imágenes

```bash
bash scripts/04-construir-imagenes.sh                        # rutalimpia/<servicio>:1.0

export REGISTRY=<cuenta>.dkr.ecr.us-east-1.amazonaws.com/rutalimpia
export TAG=1.0
bash scripts/04-construir-imagenes.sh --push                 # construye y sube
```

Las imágenes quedan como `${REGISTRY}/<servicio>:${TAG}`. El script construye de a un servicio, porque construir los 4 en paralelo puede cerrar BuildKit.

En un clúster de varios nodos las imágenes **deben** estar en un registro: una imagen local solo existe en la máquina donde se construyó.

### 6. Desplegar

```bash
bash scripts/05-desplegar.sh --con-mysql       # local

bash scripts/05-desplegar.sh                   # AWS: requiere REGISTRY, TAG y DB_HOST
```

El script comprueba los secrets, ejecuta `docker stack deploy --with-registry-auth`, espera a que todas las réplicas estén listas (600 s como máximo, configurable con `TIMEOUT`) y avisa si una actualización terminó en rollback.

| Variable | Por defecto | Descripción |
|---|---|---|
| `REGISTRY` | `rutalimpia` | Prefijo de las imágenes |
| `TAG` | `1.0` | Versión de las imágenes |
| `DB_HOST` | `mysql` | Servidor MySQL (en AWS, el endpoint de RDS) |
| `DB_USER` | `root` | Usuario de la base de datos |
| `SQS_QUEUE_URL` | vacío | Cola SQS. Vacío = modo simulado (el mensaje solo se escribe en el log) |

`docker stack deploy` **no lee archivos `.env`**: las variables se exportan en la terminal. Cada despliegue aplica el archivo completo, así que hay que exportarlas todas cada vez; si se omite `TAG`, se vuelve a la `1.0`.

### 7. Ver el estado

```bash
bash scripts/estado.sh                              # nodos, servicios y tareas por nodo
docker service logs -f rutalimpia_solicitudes       # logs de todas las réplicas
docker service ps --no-trunc rutalimpia_rutas       # historial y errores de las tareas
```

### 8. Escalar réplicas

```bash
bash scripts/escalar.sh solicitudes 4
bash scripts/escalar.sh solicitudes 2
```

Equivale a `docker service scale rutalimpia_solicitudes=4`. Es un cambio temporal: el siguiente despliegue vuelve al número de réplicas del archivo. Para dejarlo fijo, edita `replicas` en `docker-compose.yml`. MySQL no se puede escalar.

### 9. Actualizar y revertir

**Publicar una versión nueva** (usa siempre una etiqueta nueva):

```bash
export TAG=1.1
bash scripts/04-construir-imagenes.sh --push        # sin --push en local
bash scripts/05-desplegar.sh                        # agrega --con-mysql en local
```

**Actualizar un solo servicio:**

```bash
docker service update --with-registry-auth --image ${REGISTRY:-rutalimpia}/rutas:1.1 rutalimpia_rutas
```

**Recrear las tareas sin cambiar nada** (por ejemplo, para repartirlas entre nodos):

```bash
docker service update --force rutalimpia_solicitudes
```

**Revertir:** si una tarea nueva falla, Swarm vuelve solo a la versión anterior (`failure_action: rollback`). Para hacerlo a mano:

```bash
docker service rollback rutalimpia_solicitudes
```

`rollback` deshace el último cambio del servicio (un solo nivel), sea de imagen, de réplicas o de configuración. Para volver varias versiones, vuelve a desplegar con el `TAG` deseado.

### 10. Eliminar

```bash
bash scripts/eliminar.sh              # elimina el stack; conserva secrets y datos
bash scripts/eliminar.sh --secrets    # elimina además los secrets
```

El volumen `rutalimpia_mysql_datos` se conserva y guarda la contraseña con la que se creó. Si borras los secrets, al redesplegar usa la misma `DB_PASSWORD` o borra el volumen (`docker volume rm rutalimpia_mysql_datos`, **se pierden los datos**). Para disolver el clúster local: `docker swarm leave --force`.

### Uso en AWS

Con Swarm, los microservicios corren en instancias EC2 propias. Es una alternativa a los pasos de ECS de [la guía de AWS](Guia_Despliegue_AWS_RutaLimpia.md); la red, RDS y SQS de esa guía siguen sirviendo.

1. **Instancias:** EC2 x86_64 (las imágenes son `linux/amd64`) en subredes privadas de zonas distintas; por ejemplo, 3 managers. Las reservas de las 6 tareas suman 1,5 vCPU y 1,5 GB, y una actualización `start-first` necesita espacio para una tarea más. En reposo se midieron unos 220 a 240 MB por tarea.
2. **Grupos de seguridad:**
   - entre nodos (origen: el mismo grupo): 2377/tcp, 7946/tcp y udp, 4789/udp;
   - 8081 a 8084 **solo** desde el ALB interno y las Lambdas: el routing mesh también expone los endpoints internos, que no piden autenticación;
   - RDS: 3306 desde el grupo de los nodos.
3. **ECR:** crea los repositorios `rutalimpia/autenticacion`, `rutalimpia/solicitudes`, `rutalimpia/flota` y `rutalimpia/rutas`. Inicia sesión en la máquina que sube las imágenes y en el manager que despliega:
   ```bash
   aws ecr get-login-password --region us-east-1 \
     | docker login --username AWS --password-stdin <cuenta>.dkr.ecr.us-east-1.amazonaws.com
   ```
4. **Clúster:** pasos [1](#1-iniciar-el-manager) a [3](#3-añadir-nodos-manager).
5. **Secrets:** paso [4](#4-crear-los-secrets), con la contraseña de RDS y el **mismo** `JWT_SECRET` que use el Lambda authorizer.
6. **Imágenes y despliegue**, sin `docker-compose.mysql.yml` (es decir, sin `--con-mysql`):
   ```bash
   export REGISTRY=<cuenta>.dkr.ecr.us-east-1.amazonaws.com/rutalimpia
   export TAG=1.0
   export DB_HOST=<endpoint-rds>
   export DB_USER=<usuario-rds>
   export SQS_QUEUE_URL=<url-de-la-cola>
   bash scripts/04-construir-imagenes.sh --push     # en la máquina con los repositorios ms-*
   bash scripts/05-desplegar.sh                     # en un manager
   ```
7. **Balanceador:** un target group de tipo *instance* por puerto (8081 a 8084) con todos los nodos y health check `/actuator/health`, y reglas por ruta (`/v1/auth*`, `/v1/solicitudes*`, `/v1/flota*`, `/v1/rutas*`).

Consideraciones:

- El token de ECR dura 12 horas. Si un nodo necesita descargar una imagen después, vuelve a iniciar sesión y despliega de nuevo, o instala `amazon-ecr-credential-helper` en los nodos.
- Para enviar a SQS, el rol de las instancias necesita `sqs:SendMessage`, y el *hop limit* de los metadatos (IMDSv2) debe ser 2 para que los contenedores obtengan las credenciales.

### Decisiones técnicas

#### Réplicas

| Servicio | Réplicas | Motivo |
|---|---|---|
| solicitudes | 2 | Punto de entrada de los vecinos. La caída de una tarea no interrumpe el servicio. |
| rutas | 2 | Los conductores lo usan en terreno durante toda la jornada. |
| autenticacion | 1 | Poco tráfico (registro y login). El JWT dura 8 horas: una caída breve solo afecta a quien intente ingresar en ese momento. |
| flota | 1 | Lo usa la asignación asíncrona, que reintenta desde SQS. |
| mysql | 1 | Un único proceso puede escribir en el volumen. |

- **Escalabilidad:** los microservicios no guardan sesión en memoria (la identidad viaja en el JWT y los datos están en la base), así que se escalan en horizontal con un comando. La reserva de camiones es atómica en la base, por lo que flota también admite más réplicas.
- **Disponibilidad:** autenticacion y flota, con una réplica, quedan sin atención mientras Swarm reemplaza una tarea caída (lo que tarde en arrancar, cerca de 1 minuto). Si eso no es aceptable, basta subirlas a 2.
- **Mantenibilidad:** el número de réplicas queda versionado en el archivo.

#### Actualización y reversión (`update_config`, `rollback_config`)

- `order: start-first`: la tarea nueva debe estar sana antes de detener la antigua, también cuando hay una sola réplica. A cambio, se necesitan recursos para una tarea extra.
- `parallelism: 1` y `delay: 10s`: se cambia de a una tarea, y un error afecta como máximo a la que se está reemplazando.
- `failure_action: rollback` y `monitor: 60s`: si la tarea nueva falla mientras se la vigila, Swarm vuelve a la versión anterior sin intervención.
- `rollback_config` con `order: stop-first`: la reversión libera recursos antes de crear la tarea anterior, así no depende de tener capacidad sobrante. Con una sola réplica, esto implica una interrupción breve durante la reversión.

En la prueba local, con 2 réplicas, una actualización forzada de solicitudes se completó sin peticiones fallidas (231 de 231 respondidas).

#### Reinicio (`restart_policy`)

- `condition: on-failure`: una tarea que termina con error o queda `unhealthy` se reemplaza. Cubre el arranque en que MySQL aún no está listo, ya que Swarm no ordena el inicio de los servicios.
- `delay: 10s`: evita un ciclo de reinicios inmediatos mientras la base se inicializa.
- `max_attempts: 10` con `window: 60s`: el límite se cuenta **dentro de la ventana**. Con 10 s de espera no caben 10 fallos en 60 s, así que en la práctica Swarm reintenta hasta que la aplicación arranca. La contrapartida es que un error permanente (por ejemplo, una contraseña equivocada) también se reintenta sin fin y hay que detectarlo con `docker service ps`.

En la prueba local, al borrar a la fuerza un contenedor de solicitudes, el servicio volvió a 2/2 en 47 s sin peticiones fallidas.

#### Límites de recursos y arranque (`resources`, `healthcheck`)

- `reservations` (0,25 CPU y 256 MB): Swarm solo ubica una tarea en un nodo que pueda garantizarlas. Así se planifica cuántas réplicas caben.
- `limits` (1 CPU y 512 MB): un servicio con fallas no agota el nodo. La JVM usa hasta el 75 % de la memoria del contenedor como heap.
- **1 CPU y no 0,5:** arrancar Spring consume mucha CPU. Con 0,5 CPU se midieron cerca de 108 s, más de lo que tolera el healthcheck de la imagen, y las tareas se reiniciaban en bucle; con 1 CPU, una instancia tarda cerca de 47 s (65 a 75 s al arrancar las 6 a la vez).
- **`start_period: 120s`:** margen para nodos más lentos. Es el único campo del healthcheck que se cambia; el comando, el intervalo y los reintentos vienen de cada imagen. No retrasa a una tarea sana: pasa a `healthy` en cuanto responde.
- En nodos pequeños los límites pueden sumar más CPU de la disponible: no impide el despliegue (cuentan las reservas), pero los arranques simultáneos se vuelven más lentos.

#### Red overlay y routing mesh

- La red `backend` conecta las tareas de todos los nodos y resuelve cada servicio por su nombre (`http://solicitudes:8082`), repartiendo entre sus réplicas. Escalar o mover tareas no obliga a cambiar configuración.
- El routing mesh publica cada puerto en todos los nodos y envía la petición a una tarea sana, esté donde esté. El balanceador externo puede apuntar a cualquier nodo.
- `attachable: true` permite conectar un contenedor temporal para diagnosticar.
- MySQL no publica puertos: solo se accede desde la red overlay.

#### Secrets

- Swarm guarda los secrets cifrados y los entrega solo a los nodos que ejecutan tareas que los usan, como archivos en memoria dentro de `/run/secrets/`. Spring los lee con `configtree`.
- No aparecen en el repositorio, en la imagen, en las variables de entorno ni en `docker service inspect`.
- Mínimo privilegio: la clave JWT solo la recibe autenticacion.
- `external: true` separa su ciclo de vida del despliegue: el mismo archivo sirve en todos los entornos y cada uno tiene sus propios valores.

#### Ubicación de MySQL

- **Local:** va en un archivo aparte, con 1 réplica, volumen con nombre y restricción `node.role == manager`. Con un único manager queda siempre en el mismo nodo, donde está el volumen. No es de alta disponibilidad. Con varios managers, el volumen local no sigue a la tarea: habría que fijarla con una etiqueta de nodo.
- **AWS:** se usa RDS, que ofrece respaldos, parches y opción Multi-AZ. El clúster queda sin estado, así que se pueden agregar, quitar o reemplazar nodos sin mover datos.
- Cada microservicio tiene su propia base (`db_<servicio>`), aunque compartan servidor.

### Problemas frecuentes

| Síntoma | Causa y solución |
|---|---|
| `image ... could not be accessed on a registry` al desplegar en local | Normal con imágenes locales en un solo nodo. En varios nodos usa ECR. |
| `Ignoring unsupported options: build` | Normal: Swarm no construye imágenes. |
| Tareas fallidas con `Communications link failure` en el primer despliegue | MySQL aún no estaba listo. Swarm reintenta. |
| `Access denied for user` | La contraseña del secret no coincide con la del volumen o de RDS. Ver [Eliminar](#10-eliminar). |
| Reconstruiste una imagen con el mismo `TAG` y no cambia nada | Usa un `TAG` nuevo, o en local `docker service update --force`. |
| Tareas en `Pending` | Ningún nodo cumple las reservas o la restricción: revisa `docker service ps --no-trunc`. |
