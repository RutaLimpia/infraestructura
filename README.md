# RutaLimpia - Infraestructura

[![CI/CD](https://github.com/RutaLimpia/infraestructura/actions/workflows/ci-cd.yml/badge.svg)](https://github.com/RutaLimpia/infraestructura/actions/workflows/ci-cd.yml)

Documentación de arquitectura y despliegue del caso RutaLimpia, en AWS y con Docker Swarm.

## Tabla de contenido

- [Guía de despliegue en AWS](Guia_Despliegue_AWS_RutaLimpia.md): requisitos, paso a paso, CI/CD, operación, pruebas, seguridad y problemas conocidos
- [Diagrama de arquitectura](Solucion_Caso02_RutaLimpia_v3.drawio) (se abre en [draw.io](https://app.diagrams.net))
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
- [Infraestructura AWS (CloudFormation)](#infraestructura-aws-cloudformation)
  - [Qué crea la plantilla](#qué-crea-la-plantilla)
  - [Diagrama de la infraestructura](#diagrama-de-la-infraestructura)
  - [Desplegar la infraestructura](#desplegar-la-infraestructura)
  - [Contraseña de RDS](#contraseña-de-rds)
  - [Acceso a los nodos](#acceso-a-los-nodos)
  - [Red: VPC por defecto sin NAT, SSM sin SSH](#red-vpc-por-defecto-sin-nat-ssm-sin-ssh)
  - [Costos y apagado](#costos-y-apagado)
  - [Eliminar la infraestructura](#eliminar-la-infraestructura)
- [Docker Swarm en AWS](#docker-swarm-en-aws)
  - [Orden de los scripts](#orden-de-los-scripts)
  - [Manejo de secretos](#manejo-de-secretos)
  - [Operar el clúster](#operar-el-clúster)
  - [Añadir un nodo worker en AWS](#añadir-un-nodo-worker-en-aws)
  - [Añadir un nodo manager en AWS](#añadir-un-nodo-manager-en-aws)
  - [Prueba de disponibilidad](#prueba-de-disponibilidad)
  - [Un manager y dos workers](#un-manager-y-dos-workers)
- [API Gateway](#api-gateway)
  - [Rutas](#rutas)
  - [Authorizer: JWT y rol por ruta](#authorizer-jwt-y-rol-por-ruta)
  - [Cabeceras que impiden la suplantación](#cabeceras-que-impiden-la-suplantación)
  - [Throttling](#throttling)
  - [Access logs](#access-logs)
  - [Desplegar](#desplegar)
  - [Ejemplos](#ejemplos)
- [CI/CD](#cicd)
  - [Pipelines por repositorio](#pipelines-por-repositorio)
  - [Pipeline de infraestructura (IE5)](#pipeline-de-infraestructura-ie5)
  - [Credenciales del Learner Lab](#credenciales-del-learner-lab)
  - [Versiones por servicio](#versiones-por-servicio)
  - [Actualizar un servicio](#actualizar-un-servicio)
  - [Escaneo de ECR](#escaneo-de-ecr)
- [Reconstrucción en otra cuenta](#reconstrucción-en-otra-cuenta)

## Contenido

| Archivo | Descripción |
|---|---|
| [`Guia_Despliegue_AWS_RutaLimpia.md`](Guia_Despliegue_AWS_RutaLimpia.md) | Guía de despliegue y operación en AWS: requisitos, arquitectura, despliegue automático (pipelines) y manual (scripts), CI/CD, operación del Swarm, pruebas de humo, seguridad, costos, reconstrucción, problemas conocidos y decisiones. |
| [`Solucion_Caso02_RutaLimpia_v3.drawio`](Solucion_Caso02_RutaLimpia_v3.drawio) | Diagrama de la arquitectura actual (Swarm en EC2, API Gateway con authorizer, Lambdas, RDS, SQS con DLQ, ECR, SSM y GitHub Actions). Se abre en [draw.io](https://app.diagrams.net). |
| `Solucion_Caso02_RutaLimpia_v2.drawio` | Diagrama de la versión anterior de la solución. Se conserva como historial; ya no refleja el despliegue. |
| `Ficha_Guia_1_3_2_RutaLimpia.md` | Fichas de alcance, responsabilidades e interacciones de cada microservicio. |
| `swarm/docker-compose.yml` | Stack de Docker Swarm con los 4 microservicios. |
| `swarm/docker-compose.mysql.yml` | MySQL para el entorno local. En AWS no se usa (RDS). |
| `swarm/scripts/` | Scripts para iniciar el clúster, crear secrets, construir, desplegar, escalar, ver estado y eliminar. |
| `aws/infra.yml` | Plantilla CloudFormation de la infraestructura base en AWS. |
| `aws/*-infra.sh`, `aws/salidas.sh` | Scripts para desplegar la infraestructura, leer sus salidas y eliminarla. |
| `aws/api.yml`, `aws/desplegar-api.sh` | API Gateway: plantilla CloudFormation y su despliegue. |
| `aws/dlq-reprocesar.sh` | Devuelve los mensajes de la DLQ a la cola de asignación. |
| `aws/swarm-*.sh`, `aws/guardar-secretos.sh`, `aws/subir-imagenes.sh` | Swarm en AWS: secretos, clúster, imágenes, despliegue y estado, por SSM. |
| `aws/swarm-actualizar-servicio.sh` | Actualiza un solo servicio del Swarm a una imagen (lo usan los pipelines de los microservicios). |
| `aws/actualizar-credenciales-github.sh` | Sube las credenciales del Learner Lab a GitHub como secrets de los pipelines. |
| `.github/workflows/ci-cd.yml` | Pipeline de infraestructura como código: valida, aprovisiona y comprueba. |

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
| Local | `docker-compose.yml` + `docker-compose.mysql.yml` | locales `rutalimpia/<servicio>:1.1` | contenedor MySQL 8.4 |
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
       1 réplica    2 réplicas    2 réplicas   2 réplicas
            │         ▲  │         ▲  │         │ │  │
            │         │  │         └──┼─────────┘ │  │
            │         └──┼────────────┼───────────┘  │
 ═══════════╧════════════╧════════════╧══════════════╧  red overlay "backend"
                              │
              local ──────────┴────────── AWS
        mysql (1 réplica, manager,     Amazon RDS
        volumen mysql_datos,           (DB_HOST=<endpoint>)
        sin puertos publicados)

 Llamadas entre servicios (por nombre, dentro de la red):
 rutas → http://flota:8083        devuelve la capacidad del camión al cerrar un retiro
 rutas → http://solicitudes:8082  informa el resultado del retiro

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
bash scripts/04-construir-imagenes.sh                        # rutalimpia/<servicio>:1.1

export REGISTRY=<cuenta>.dkr.ecr.us-east-1.amazonaws.com/rutalimpia
export TAG=1.1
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
| `TAG` | `1.1` | Versión de las imágenes |
| `DB_HOST` | `mysql` | Servidor MySQL (en AWS, el endpoint de RDS) |
| `DB_USER` | `root` | Usuario de la base de datos |
| `SQS_QUEUE_URL` | vacío | Cola SQS. Vacío = modo simulado (el mensaje solo se escribe en el log) |
| `DB_POOL_SIZE` | `5` | Conexiones a la base por réplica |

`docker stack deploy` **no lee archivos `.env`**: las variables se exportan en la terminal. Cada despliegue aplica el archivo completo, así que hay que exportarlas todas cada vez; si se omite `TAG`, se vuelve a la `1.1`.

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
export TAG=1.2
bash scripts/04-construir-imagenes.sh --push        # sin --push en local
bash scripts/05-desplegar.sh                        # agrega --con-mysql en local
```

**Actualizar un solo servicio:**

```bash
docker service update --with-registry-auth --image ${REGISTRY:-rutalimpia}/rutas:1.2 rutalimpia_rutas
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

En AWS, los microservicios corren en un Swarm de 3 instancias EC2 (1 manager y 2 workers). La [guía de despliegue](Guia_Despliegue_AWS_RutaLimpia.md) recorre el proceso completo.

1. Crea la [infraestructura con CloudFormation](#infraestructura-aws-cloudformation).
2. Inicia el clúster y despliega con los scripts de [Docker Swarm en AWS](#docker-swarm-en-aws). Los pasos manuales de arriba sirven para entender el proceso o para otro entorno.

Capacidad: las reservas de las 7 tareas suman 1,75 vCPU y 1,75 GB, y una actualización `start-first` necesita espacio para una tarea más. En reposo se midieron unos 220 a 240 MB por tarea.

### Decisiones técnicas

#### Réplicas

| Servicio | Réplicas | Motivo |
|---|---|---|
| solicitudes | 2 | Punto de entrada de los vecinos. La caída de una tarea no interrumpe el servicio. |
| rutas | 2 | Los conductores lo usan en terreno durante toda la jornada. |
| autenticacion | 1 | Poco tráfico (registro y login). El JWT dura 8 horas: una caída breve solo afecta a quien intente ingresar en ese momento. |
| flota | 2 | La Lambda de asignación depende de ella; con 1 réplica, la caída de su nodo la dejaba cerca de 1 minuto sin servicio. |
| mysql | 1 | Un único proceso puede escribir en el volumen. |

- **Escalabilidad:** los microservicios no guardan sesión en memoria (la identidad viaja en el JWT y los datos están en la base), así que se escalan en horizontal con un comando. La reserva de camiones es atómica en la base, por lo que flota admite varias réplicas.
- **Disponibilidad:** autenticacion, con una réplica, queda sin atención mientras Swarm reemplaza una tarea caída (lo que tarde en arrancar, cerca de 1 minuto). En AWS, el registro y el login los atiende una Lambda, así que no depende de esa réplica.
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

#### Reparto entre zonas (`placement`)

Todos los microservicios declaran `placement.preferences: spread: node.labels.zona`. En AWS, `swarm-iniciar.sh` etiqueta cada nodo con su zona de disponibilidad.

- **Disponibilidad:** con las réplicas en zonas distintas, la caída de una zona deja al menos una tarea atendiendo (para los servicios con 2 réplicas).
- Es una **preferencia**, no una restricción: si solo queda una zona, las tareas se ubican igual.
- **Limitación:** al actualizar con `start-first`, la tarea nueva se ubica mientras la antigua aún cuenta en su zona, y las réplicas pueden terminar juntas. En el primer despliegue con la preferencia, los tres servicios de 2 réplicas quedaron en una sola zona. Por eso existe `swarm-rebalancear.sh` (también `swarm-desplegar.sh --rebalancear`), que baja a 1 y vuelve a subir los servicios afectados: siguen atendiendo, sin redundancia durante el arranque. **No se ejecuta en cada despliegue** (reinicia servicios): se usa a mano cuando `swarm-estado.sh` muestra réplicas juntas.
- Las zonas no tienen la misma capacidad: `us-east-1b` tiene un solo nodo, que recibe una réplica de cada servicio repartido.
- **Local:** el nodo no tiene la etiqueta y el stack se despliega igual. Para ver la preferencia aplicada: `docker node update --label-add zona=local <nodo>`.

#### Red overlay y routing mesh

- La red `backend` conecta las tareas de todos los nodos y resuelve cada servicio por su nombre (rutas llama a `http://flota:8083` y a `http://solicitudes:8082`), repartiendo entre sus réplicas. Escalar o mover tareas no obliga a cambiar configuración.
- El routing mesh publica cada puerto en todos los nodos y envía la petición a una tarea sana, esté donde esté. El balanceador externo puede apuntar a cualquier nodo.
- `attachable: true` permite conectar un contenedor temporal para diagnosticar.
- MySQL no publica puertos: solo se accede desde la red overlay.

#### Secrets

- Swarm guarda los secrets cifrados y los entrega solo a los nodos que ejecutan tareas que los usan, como archivos en memoria dentro de `/run/secrets/`. Spring los lee con `configtree`.
- No aparecen en el repositorio, en la imagen, en las variables de entorno ni en `docker service inspect`.
- Mínimo privilegio: la clave JWT solo la recibe autenticacion.
- `external: true` separa su ciclo de vida del despliegue: el mismo archivo sirve en todos los entornos y cada uno tiene sus propios valores.

#### Conexiones a RDS y límite de la Lambda

`db.t3.micro` admite 61 conexiones y las comparten el Swarm y la Lambda de autenticación.

| Consumidor | Límite | Máximo |
|---|---|---|
| Swarm | `DB_POOL_SIZE=5` por réplica, 7 réplicas | 35 (50 con solicitudes en 4 y una actualización) |
| Lambda `api` | `reservedConcurrency: 5` y 1 conexión por entorno | 5 |

**Hallazgo (Fase 4).** Con 2 conexiones por entorno y sin tope de concurrencia, 30 logins simultáneos levantaron 29 entornos: 16 respuestas 200, 13 respuestas 500 (`Too many connections`) y 1 respuesta 429. RDS llegó a 59 de 61 durante varios minutos: un ataque al login podía dejar sin base a todo el sistema.

**Corrección.** Tope de 5 ejecuciones y 1 conexión. La misma prueba dio 5 respuestas 200 y 25 respuestas 503, con un máximo de 5 conexiones de la Lambda (40 en total).

- **Disponibilidad:** una ráfaga contra el login ya no afecta a los microservicios.
- **Escalabilidad:** el login queda limitado a 5 peticiones simultáneas. Crecer exige más capacidad en RDS o RDS Proxy.
- **Mantenibilidad:** el límite está versionado en `serverless.yml`.

#### Espera de solicitudes sin camión (`MaxReceiveCount`)

El caso exige que la solicitud «deberá permanecer pendiente para ser procesada posteriormente». Cuando no hay un camión con capacidad, la Lambda falla y SQS vuelve a entregar el mensaje cada 60 s. El parámetro `MaxReceiveCount` de `infra.yml` es **60** (cerca de 1 hora); antes eran 5 intentos, unos 5 minutos. En la prueba, dos solicitudes esperaron 18 minutos (19 intentos) y se asignaron solas al liberarse cupo.

Si el mensaje agota los intentos pasa a la DLQ (se conserva 14 días) y se devuelve a la cola con:

```bash
bash aws/dlq-reprocesar.sh      # usa start-message-move-task y muestra el estado
```

Un mensaje devuelto reinicia su cuenta de intentos. Contrapartida: un mensaje inválido también se reintenta 60 veces antes de llegar a la DLQ. Para cambiar el valor: `MAX_RECEIVE_COUNT=<n> bash aws/desplegar-infra.sh` (cambio en sitio).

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
| `curl http://localhost:808x` se queda sin respuesta en un nodo Linux | El routing mesh no atiende IPv6 (`::1`). Usa `http://127.0.0.1:808x`. |
| `Too many connections` en RDS | Réplicas × `DB_POOL_SIZE` llega al máximo (61 en `db.t3.micro`). Baja el pool o usa una instancia mayor. |

## Infraestructura AWS (CloudFormation)

La plantilla [`aws/infra.yml`](aws/infra.yml) crea la infraestructura base en **AWS Academy Learner Lab** (`us-east-1`) como un solo stack, `rutalimpia-infra`. No crea roles IAM: las instancias usan `LabInstanceProfile`.

### Qué crea la plantilla

| Recurso | Detalle |
|---|---|
| Security groups | `rutalimpia-sg-alb`, `-sg-swarm`, `-sg-rds`, `-sg-lambda` y `-sg-vpclink` (EC2 no admite nombres que empiecen con `sg-`) |
| RDS | MySQL 8.4, `db.t3.micro`, 20 GB gp3, privada, una zona, sin respaldos, usuario `admin` |
| SQS | `rutalimpia-asignacion` (visibilidad 60 s) y `rutalimpia-asignacion-dlq` (tras `MaxReceiveCount` intentos, 60 por defecto) |
| ECR | `rutalimpia/autenticacion`, `solicitudes`, `flota` y `rutas`; escaneo al subir; conserva 10 imágenes |
| EC2 | `rl-manager` (zona a), `rl-worker-1` (zona b) y `rl-worker-2` (zona a): `t3.medium`, Amazon Linux 2023, disco de 20 GB, con Docker y git |
| ALB interno | HTTP 80; `/v1/solicitudes*` → 8082, `/v1/flota*` → 8083, `/v1/rutas*` → 8084; lo demás responde 404 |

Entrada permitida por cada security group:

| Grupo | Puertos | Origen |
|---|---|---|
| sg-alb | 80/tcp | sg-lambda y sg-vpclink |
| sg-swarm | 8081-8084/tcp | sg-alb |
| sg-swarm | 2377/tcp, 7946/tcp y udp, 4789/udp | sg-swarm (entre nodos) |
| sg-rds | 3306/tcp | sg-swarm y sg-lambda |
| sg-lambda, sg-vpclink | ninguno | — |

- **MySQL 8.4 y no 8.0:** el soporte estándar de 8.0 en RDS terminó el 31-07-2026, y crearla activa el cobro de Extended Support. 8.4 es además la versión del entorno local.
- **Un manager:** ver la [justificación y sus límites](#un-manager-y-dos-workers).
- La plantilla **no inicia el Swarm** ni despliega los servicios: lo hacen los scripts de [Docker Swarm en AWS](#docker-swarm-en-aws). Las Lambdas de autenticación y asignación se despliegan desde sus repositorios (`ms-autenticacion` y `ms-asignacion`), que leen los outputs de este stack, y el [API Gateway](#api-gateway) con `aws/desplegar-api.sh`. El ALB no tiene regla para `/v1/auth*`: esas rutas las atiende la Lambda.

Las salidas del stack (endpoint de RDS, cola, repositorios, DNS del ALB, instancias, grupos y subredes) se exportan con el prefijo `rutalimpia-`, por ejemplo `rutalimpia-RdsEndpoint`.

### Diagrama de la infraestructura

```
                 (fases siguientes)
            API Gateway ──► VPC Link (sg-vpclink)        Lambdas (sg-lambda)
                                    │ :80                  │ :80     │ :3306
                                    ▼                      │         │
  VPC por defecto        ┌──────────────────────┐          │         │
                         │ ALB interno (sg-alb) │◄─────────┘         │
                         └──────────┬───────────┘                    │
                       :8082 / :8083 / :8084                         │
            ┌───────────────────────┼───────────────────────┐        │
            ▼                       ▼                       ▼        │
   ┌─────────────────┐     ┌─────────────────┐     ┌─────────────────┐
   │ rl-manager  (a) │◄───►│ rl-worker-1 (b) │◄───►│ rl-worker-2 (a) │  sg-swarm
   └────────┬────────┘     └────────┬────────┘     └────────┬────────┘
            └───────────────────────┼───────────────────────┘        │
                              :3306 ▼                                │
                         ┌──────────────────────┐                    │
                         │ RDS MySQL (sg-rds)   │◄───────────────────┘
                         └──────────────────────┘
   Servicios regionales: ECR (imágenes) · SQS (asignación + DLQ) · SSM (administración)
```

### Desplegar la infraestructura

Requisitos: AWS CLI v2, Bash (en Windows, Git Bash) y las credenciales vigentes del lab (**AWS Details → AWS CLI**) en `~/.aws/credentials`. `cfn-lint` es opcional.

```bash
aws sts get-caller-identity       # comprueba las credenciales
bash aws/desplegar-infra.sh       # crea o actualiza el stack
```

La primera vez tarda unos 10 minutos, casi todo por RDS. El script verifica la región, elige las subredes de `us-east-1a` y `us-east-1b` de la VPC por defecto, valida la plantilla, despliega y guarda las salidas en `aws/salidas.env` (fuera de git).

| Variable opcional | Efecto |
|---|---|
| `DB_PASSWORD` | Contraseña de RDS en lugar de la del archivo |
| `INSTANCE_TYPE` | Tipo de instancia de los 3 nodos |
| `PROJECT_NAME` | Prefijo de los recursos (por defecto `rutalimpia`) |
| `ACTUALIZAR_AMI=1` | Toma la AMI más reciente. **Reemplaza las 3 instancias** |

```bash
bash aws/salidas.sh               # vuelve a generar aws/salidas.env
source aws/salidas.env && echo "$RDS_ENDPOINT"
```

**AMI fijada.** El primer despliegue guarda la AMI en el parámetro `/rutalimpia/ami-id` de SSM. Sin esto, cada despliegue posterior a la publicación de una AMI nueva reemplazaría los nodos y se perdería el Swarm.

**Desde un pipeline** se usa el mismo script, con las credenciales y `DB_PASSWORD` como secretos del pipeline. Si la variable `CI` está definida y falta la contraseña en un stack nuevo, el script se detiene en lugar de generar una que se perdería con el runner.

### Contraseña de RDS

El script la obtiene en este orden: la variable `DB_PASSWORD`, el archivo `aws/.secretos.env` y, si el stack aún no existe, una aleatoria de 20 letras y números que guarda en ese archivo.

- `aws/.secretos.env` está en `.gitignore`: **no está en el repositorio**. Quien despliegue desde otro equipo la necesita; compártela por un canal seguro.
- La plantilla la recibe como parámetro `NoEcho` y ningún script la imprime.
- Si el stack ya existe y no hay variable ni archivo, se conserva la contraseña actual.
- El Swarm usa la misma contraseña a través de [Parameter Store](#manejo-de-secretos), con `DB_USER=admin`. En el mismo archivo queda `JWT_SECRET`.

### Acceso a los nodos

No hay SSH. Los comandos se envían con SSM:

```bash
source aws/salidas.env
id=$(aws ssm send-command --instance-ids "$MANAGER_INSTANCE_ID" \
  --document-name AWS-RunShellScript --parameters 'commands=["docker version"]' \
  --query Command.CommandId --output text)
aws ssm wait command-executed --command-id "$id" --instance-id "$MANAGER_INSTANCE_ID"
aws ssm get-command-invocation --command-id "$id" --instance-id "$MANAGER_INSTANCE_ID" \
  --query StandardOutputContent --output text
```

Los comandos de SSM se ejecutan como `root`. La preparación de cada nodo (UserData) queda registrada en `/var/log/cloud-init-output.log`.

### Red: VPC por defecto sin NAT, SSM sin SSH

- **VPC por defecto:** ya existe en el lab, con subredes en varias zonas y salida a internet.
- **Sin NAT Gateway:** cobra por hora y por tráfico. Los nodos tienen IP pública para salir a internet (paquetes, ECR, SSM, SQS), y su security group no admite ninguna conexión entrante desde internet. RDS y el ALB no son públicos. En producción irían en subredes privadas con NAT o endpoints de VPC.
- **SSM en vez de SSH:** el puerto 22 está cerrado. El acceso se controla con IAM, no hay que repartir llaves y cada comando queda registrado en AWS. El key pair `vockey` está asignado, pero no se usa.
- **ALB interno:** solo admite tráfico desde `sg-lambda` y `sg-vpclink`. Un `curl` al ALB desde un nodo no responde, y es lo esperado.

### Costos y apagado

Estimación con precios bajo demanda de `us-east-1`, de referencia (la API de precios está bloqueada en el lab):

| Recurso | US$ por hora |
|---|---|
| 3 × EC2 `t3.medium` | 0,125 |
| ALB (sin tráfico) | 0,023 |
| RDS `db.t3.micro` | 0,017 |
| 3 IPv4 públicas | 0,015 |
| Discos: 60 GB EC2 y 20 GB RDS | 0,010 |
| SQS, ECR, SSM, Lambda, API Gateway y VPC Link (uso de este proyecto) | ~0 |
| **Total** | **≈ 0,19** (≈ 4,6 al día, ≈ 139 al mes) |

Las `t3` funcionan en modo `unlimited`: un uso alto y sostenido de CPU agrega un cargo. El presupuesto del lab es limitado. Para pausar sin borrar:

```bash
source aws/salidas.env
aws ec2 stop-instances --instance-ids "$MANAGER_INSTANCE_ID" "$WORKER1_INSTANCE_ID" "$WORKER2_INSTANCE_ID"
aws rds stop-db-instance --db-instance-identifier rutalimpia-db
```

Para reanudar: `start-instances` y `start-db-instance`. En pausa siguen cobrando los discos y el ALB (≈ 0,03 por hora), y RDS se vuelve a encender solo a los 7 días. Las IP privadas se mantienen, así que el Swarm se recupera; las públicas cambian. Para dejar el costo en cero, elimina el stack.

### Eliminar la infraestructura

```bash
bash aws/eliminar-infra.sh        # pide escribir rutalimpia-infra
```

Borra **todo**, incluidos los datos de RDS (sin snapshot final) y las imágenes de ECR. Elimina también los parámetros de SSM (AMI, secretos, token y `/rutalimpia/tag/*`) y `aws/salidas.env`; conserva `aws/.secretos.env`. Antes hay que borrar los stacks que dependen de este: `rutalimpia-api` (importa sus exports) y los de las Lambdas (`ms-asignacion-dev` y `ms-autenticacion-dev`, con `npx serverless@3.38.0 remove --stage dev`), que usan su red.

## Docker Swarm en AWS

El Swarm corre en las instancias creadas por CloudFormation, con RDS como base y la cola SQS real. Todo se opera desde tu equipo (o un pipeline) con **SSM Run Command**, sin SSH.

Requisitos: el stack `rutalimpia-infra` creado, credenciales vigentes del lab, Docker en el equipo que construye las imágenes y los repositorios `ms-*` junto a este. Los comandos de esta sección se ejecutan desde la raíz del repositorio.

### Orden de los scripts

```bash
bash aws/guardar-secretos.sh    # 1
bash aws/swarm-iniciar.sh       # 2
bash aws/swarm-secretos.sh      # 3
bash aws/subir-imagenes.sh      # 4
bash aws/swarm-desplegar.sh     # 5
bash aws/swarm-estado.sh        # comprobar
```

| Script | Dónde actúa | Qué hace |
|---|---|---|
| `guardar-secretos.sh` | tu equipo → SSM | Guarda la contraseña de RDS y la clave JWT como `SecureString`. Genera `JWT_SECRET` si no existe. |
| `swarm-iniciar.sh` | los 3 nodos | `swarm init` en el manager, publica el token, une los workers y etiqueta cada nodo con `zona=<AZ>`. |
| `swarm-secretos.sh` | manager | Crea los secrets del Swarm desde Parameter Store. `--rotar` los recrea (requiere quitar el stack). |
| `subir-imagenes.sh` | tu equipo → ECR | Construye `linux/amd64` de a una imagen y sube las etiquetas `TAG` y `latest`. |
| `swarm-desplegar.sh` | manager | Copia el compose, toma el lock de despliegue, inicia sesión en ECR con el rol de la instancia, despliega con la versión de cada servicio guardada en SSM y espera las réplicas. Con `--rebalancear` reparte además las réplicas entre zonas. |
| `swarm-actualizar-servicio.sh <servicio> <tag>` | manager | Actualiza **un** servicio: lock, login en ECR, `docker service update`, espera, comprobación de salud y registro del tag en SSM. Es el paso de despliegue de los pipelines. |
| `actualizar-credenciales-github.sh` | tu equipo → GitHub | Sube las credenciales del lab como secrets de la organización. Ejecutar al iniciar cada sesión del lab. |
| `swarm-estado.sh` | manager y ALB | Nodos, servicios, tareas por nodo y salud de los target groups. |
| `swarm-rebalancear.sh` | manager | Reparte entre zonas los servicios cuyas réplicas quedaron juntas. Reinicia servicios: se ejecuta a mano o con `swarm-desplegar.sh --rebalancear`, no en cada despliegue. |
| `swarm-comando.sh "<cmd>"` | manager | Ejecuta un comando cualquiera. Útil para la demostración y para depurar. |

Se pueden repetir: lo que ya está hecho se conserva o se informa (`swarm-iniciar.sh` vuelve a guardar el token cada vez).

| Variable | Scripts | Por defecto |
|---|---|---|
| `TAG` | `subir-imagenes`, `swarm-desplegar` | `1.1` en `subir-imagenes`. En `swarm-desplegar`, si se define, fuerza esa versión en los 4 servicios; si no, se usa la de SSM |
| `ESPERA_LOCK` | `swarm-desplegar`, `swarm-actualizar-servicio` | `900` segundos |
| `TIMEOUT` | `swarm-desplegar`, `swarm-comando` | `600` y `300` segundos |
| `DB_POOL_SIZE` | `swarm-desplegar` | `5` |
| `DB_PASSWORD`, `JWT_SECRET` | `guardar-secretos` | de `aws/.secretos.env` |

**Publicar una versión nueva a mano:** `TAG=1.2 bash aws/subir-imagenes.sh && TAG=1.2 bash aws/swarm-desplegar.sh`. Se actualiza de a una réplica, con `start-first` y rollback automático (ver [decisiones técnicas](#decisiones-técnicas)). Un solo servicio: `bash aws/swarm-actualizar-servicio.sh <servicio> <tag>`. En el día a día lo hacen los pipelines (ver [CI/CD](#cicd)).

**Versión de cada servicio.** El compose usa una variable por servicio (`TAG_AUTENTICACION`, `TAG_SOLICITUDES`, `TAG_FLOTA` y `TAG_RUTAS`, `1.1` por defecto). En AWS, la versión desplegada de cada uno queda en Parameter Store (`/rutalimpia/tag/<servicio>`) y `swarm-desplegar.sh` la lee: redesplegar el stack nunca revierte un servicio a una versión antigua. Si defines `TAG`, se fuerza en los 4 y se guarda al terminar. Detalle en [Versiones por servicio](#versiones-por-servicio).

**Pipeline:** los scripts de `aws/` no hacen preguntas (salvo `eliminar-infra.sh`, que pide confirmar) y funcionan en un runner de GitHub Actions: no dependen de `aws/salidas.env` (si falta, leen los outputs del stack) ni de `aws/.secretos.env` (`desplegar-infra.sh` conserva la contraseña de RDS del stack existente y, en un pipeline, **nunca genera una nueva**). Necesitan credenciales de AWS y, para `guardar-secretos.sh`, `DB_PASSWORD` y `JWT_SECRET`.

### Manejo de secretos

```
 aws/.secretos.env (fuera de git)  o  secretos del pipeline
          │ guardar-secretos.sh
          ▼
 SSM Parameter Store, SecureString (cifrado con la clave aws/ssm)
   /rutalimpia/db-password          ─┐  swarm-secretos.sh (en el manager, con su rol)
   /rutalimpia/jwt-secret           ─┴──► docker secret ──► /run/secrets/ del contenedor

   /rutalimpia/swarm-worker-token       lo escribe el manager y lo leen los workers
```

- Ningún secreto viaja en el texto de `send-command` (queda en el historial de SSM) ni se imprime. Los comandos remotos solo llevan **nombres** de parámetros; cada nodo lee el valor con su rol (`LabInstanceProfile`).
- La contraseña y la clave JWT pasan por tubería a `docker secret create`, sin archivos intermedios.
- El token se escribe con `docker swarm join-token -q worker | aws ssm put-parameter`. `docker swarm join` solo lo admite como argumento, así que es visible un instante en la lista de procesos del propio nodo.
- Límite del lab: todo lo que use `LabRole` puede leer estos parámetros.
- Las imágenes se descargan con un token temporal de ECR; la sesión se cierra al terminar cada script.

**Rotar la contraseña** (con interrupción): quitar el stack (`bash aws/swarm-comando.sh 'docker stack rm rutalimpia'`), poner la nueva en `aws/.secretos.env`, `bash aws/desplegar-infra.sh` (la cambia en RDS), y luego `guardar-secretos.sh`, `swarm-secretos.sh --rotar` y `swarm-desplegar.sh`. **Rotar el token:** `docker swarm join-token --rotate worker` en el manager (descartando la salida) y `swarm-iniciar.sh`.

### Operar el clúster

```bash
bash aws/swarm-comando.sh "docker service ls"
bash aws/swarm-comando.sh "docker service logs --tail 50 rutalimpia_solicitudes"
TIMEOUT=600 bash aws/swarm-comando.sh "docker service scale rutalimpia_solicitudes=4"
TIMEOUT=600 bash aws/swarm-comando.sh "docker service update --force rutalimpia_solicitudes"
bash aws/swarm-comando.sh "curl -s http://127.0.0.1:8082/actuator/health"
```

- Usa `127.0.0.1`, no `localhost`: en Linux el routing mesh deja sin respuesta las conexiones por IPv6.
- La salida de SSM se corta en 24.000 caracteres: filtra los logs largos.
- No incluyas secretos en el comando.

**Conexiones a RDS.** `db.t3.micro` admite 61. Con el pool por defecto de 10, las réplicas las agotaban y no se podía abrir ni una sesión de diagnóstico. Con `DB_POOL_SIZE=5`, las 7 réplicas usan 35; con solicitudes en 4 réplicas y una tarea extra de actualización, 50. A eso se suman como máximo 5 de la Lambda de autenticación (ver [Conexiones a RDS y límite de la Lambda](#conexiones-a-rds-y-límite-de-la-lambda)).

**Si el lab detiene las instancias:** conservan sus IP privadas, por lo que el Swarm debería recuperarse al encenderlas. Comprueba con `swarm-estado.sh` y ejecuta `swarm-rebalancear.sh`.

### Añadir un nodo worker en AWS

1. En [`aws/infra.yml`](aws/infra.yml), copia el recurso `Worker2` como `Worker3`: cambia la subred si corresponde, el hostname del `UserData` y la etiqueta `Name` a `rl-worker-3`, y deja `SwarmRole: worker`.
2. Agrega `- Id: !Ref Worker3` a `Targets` de los 3 target groups.
3. `bash aws/desplegar-infra.sh` y espera a que la instancia aparezca `Online` en SSM.
4. `bash aws/swarm-iniciar.sh`: encuentra la instancia por las etiquetas del stack, la une y la etiqueta con su zona.
5. Las tareas no se mueven solas: `docker service update --force rutalimpia_<servicio>`.

Para retirarlo: `docker node update --availability drain rl-worker-3`, esperar a que se muevan sus tareas, quitar el recurso de la plantilla, desplegar y `docker node rm rl-worker-3`.

### Añadir un nodo manager en AWS

Un manager se obtiene promoviendo un worker (el security group ya permite 2377 entre nodos):

```bash
bash aws/swarm-comando.sh "docker node promote rl-worker-1 rl-worker-2"
bash aws/swarm-comando.sh "docker node ls"     # MANAGER STATUS: Leader / Reachable
```

Para un manager en una instancia nueva, añádela primero como worker (pasos anteriores) y luego promuévela. Pasa de 1 a **3**, nunca a 2: con 2 managers, la caída de cualquiera deja al clúster sin quórum. Para revertir: `docker node demote <nodo>`.

Los scripts envían las órdenes a `rl-manager`. Si ese nodo cae y hay otros managers, indica el ID de uno en `MANAGER_INSTANCE_ID` dentro de `aws/salidas.env`.

### Prueba de disponibilidad

Prueba del 30-11-2026. En el manager, un bucle consultó `GET /v1/solicitudes/1` (lee RDS) por el routing mesh, cerca de una vez por segundo durante 7 minutos. Mientras tanto se detuvo `rl-worker-2`, que tenía una réplica de solicitudes y las únicas de autenticacion y flota.

```bash
aws ec2 stop-instances  --instance-ids <id-rl-worker-2>
aws ec2 start-instances --instance-ids <id-rl-worker-2>
bash aws/swarm-comando.sh "docker service update --force rutalimpia_solicitudes"
```

| Hora (UTC) | Evento | Desde la orden anterior |
|---|---|---|
| 23:23:43 | `stop-instances` | — |
| 23:23:59 | El nodo pasa a `Down` y Swarm crea las tareas de reemplazo | 16 s |
| 23:24:40 | autenticacion y flota vuelven a estar `Running` en otros nodos | 57 s desde la detención |
| 23:24:48 | `start-instances` | — |
| 23:25:08 | El nodo vuelve a `Ready`, **sin tareas** | 20 s |
| 23:30:12 a 23:31:25 | `update --force`: una réplica de solicitudes vuelve a `rl-worker-2` | — |

**Resultado:** 419 peticiones, **419 exitosas y 0 fallidas**. En los target groups, `rl-worker-2` quedó `unused` (`Target.InvalidState`) mientras estuvo detenida, y `healthy` al volver.

Conclusiones y límites:

- Con **2 réplicas** en nodos distintos, solicitudes siguió respondiendo.
- Con **1 réplica**, autenticacion y flota quedaron sin servicio hasta que arrancó el reemplazo (cerca de 1 minuto); `tg-flota` no tuvo destinos sanos en ese intervalo. Por eso flota pasó después a **2 réplicas**.
- Swarm **no rebalancea solo** cuando un nodo vuelve.
- `stop-instances` apaga el sistema de forma ordenada. Una caída brusca podría causar errores mientras Swarm la detecta.
- El bucle no cubrió el rebalanceo ni pasó por el ALB (su security group no admite tráfico desde los nodos).

### Un manager y dos workers

Los managers deciden con el consenso **Raft** y necesitan mayoría (quórum = ⌊N/2⌋ + 1). Ver la [tabla de quórum](#3-añadir-nodos-manager).

| | Lab: 1 manager + 2 workers | Producción: 3 managers |
|---|---|---|
| Managers que pueden fallar | 0 | 1 |
| Si cae `rl-manager` | Las tareas de los workers siguen atendiendo, pero no se puede desplegar, escalar ni reemplazar tareas hasta que vuelva | Otro manager asume y el clúster sigue operando |
| Si cae un worker | Sus tareas se reprograman en los demás nodos | Igual |
| Coordinación | Mínima, un solo punto de administración | Más tráfico Raft y tres nodos que mantener |

- **Por qué en el lab:** muestra con claridad los dos roles, es el esquema más simple de operar y explicar, y el entorno es temporal y se puede recrear con scripts. Es una concesión: el plano de control no tiene redundancia.
- **No es por costo:** promover los dos workers usaría las mismas instancias. Para tolerar la caída del manager basta ese comando.
- **Producción:** 3 managers en **3 zonas distintas** (con solo 2 zonas, perder la que tiene 2 managers deja sin quórum), o 5 para tolerar 2 fallas; idealmente dedicados (`drain`), con los servicios en los workers.
- En este despliegue, `rl-manager` y `rl-worker-2` están en `us-east-1a`, y `rl-worker-1` en `us-east-1b`.

## API Gateway

Única entrada pública del sistema: una **HTTP API** (`rutalimpia-api`) definida en [`aws/api.yml`](aws/api.yml).

URL actual del laboratorio: `https://tv8xff987b.execute-api.us-east-1.amazonaws.com` (cambia si se vuelve a crear el stack; la vigente está en `API_URL` de `aws/salidas.env`).

### Rutas

```
                                    Internet
                                       │ HTTPS
                       ┌───────────────▼────────────────┐
                       │  API Gateway rutalimpia-api    │  throttling y access logs
                       └───┬──────────────┬─────────┬───┘
              PÚBLICAS     │   PROTEGIDAS │         │  cualquier otra ruta
                           │              │         └──────────► 404
   POST /v1/auth/registro  │   Lambda authorizer (JWT + rol)
   POST /v1/auth/login     │        │ 401 / 403 si no pasa
                           ▼        ▼
                    Lambda api    VPC Link ──► ALB interno ──► Swarm
                   (formato 1.0)
```

| Ruta | Acceso | Destino |
|---|---|---|
| `POST /v1/auth/registro` | público | Lambda `api` |
| `POST /v1/auth/login` | público | Lambda `api` |
| `POST /v1/solicitudes` | `VECINO` | solicitudes |
| `GET /v1/solicitudes` | `VECINO` | solicitudes |
| `GET /v1/solicitudes/{id}` | `VECINO` | solicitudes |
| `DELETE /v1/solicitudes/{id}` | `VECINO` | solicitudes |
| `GET /v1/rutas/conductor/{conductorId}/hojas` | `CONDUCTOR` | rutas |
| `GET /v1/rutas/hojas/{hojaRutaId}/paradas` | `CONDUCTOR` | rutas |
| `PUT /v1/rutas/paradas/{id}/resultado` | `CONDUCTOR` | rutas |

**No se publican** (responden 404 desde internet): `/v1/flota/*`, `POST /v1/rutas/hojas`, `POST /v1/rutas/paradas`, `PUT` y `GET /v1/solicitudes/{id}/estado`, y `/actuator`. Son llamadas internas: las hacen la Lambda de asignación y los propios microservicios por la red privada. No hay ruta `$default`, así que nada se publica por omisión.

### Authorizer: JWT y rol por ruta

1. Sin cabecera `Authorization`, API Gateway responde **401** sin invocar la función.
2. El Lambda authorizer (repositorio `ms-autenticacion`) valida la firma y la vigencia del JWT.
3. Comprueba el rol según la ruta: `/v1/solicitudes...` solo `VECINO`; `/v1/rutas...` solo `CONDUCTOR`; otra, ninguno.
4. Si algo falla, **403**. Si pasa, entrega `usuarioId` y `rol` a API Gateway.

El caché del authorizer está en **0 s**: la decisión depende de la ruta, y una respuesta cacheada para una ruta se aplicaría a otra. Cada petición protegida invoca la función. Una ruta protegida nueva se agrega en `aws/api.yml` **y** en `AuthorizerHandler`.

Además, cada microservicio comprueba la propiedad del recurso: un vecino que pide la solicitud de otro recibe 404.

### Cabeceras que impiden la suplantación

Los microservicios identifican al usuario por las cabeceras `X-Usuario-Id` y `X-Rol`. La integración las **sobrescribe** con los datos del token validado:

```yaml
RequestParameters:
  'overwrite:header.X-Usuario-Id': '$context.authorizer.usuarioId'
  'overwrite:header.X-Rol': '$context.authorizer.rol'
```

Lo que envíe el cliente se descarta: con el token de Ana y `X-Usuario-Id: 2`, la solicitud queda a nombre de Ana. Esto solo vale a través del API Gateway; el ALB y los puertos del Swarm confían en esas cabeceras y por eso no son accesibles desde internet.

### Throttling

| Alcance | Peticiones por segundo | Ráfaga |
|---|---|---|
| Todas las rutas (por ruta) | 50 | 100 |
| `POST /v1/auth/login` | 5 | 10 |

Al superarlo se responde **429**. Es un límite **aproximado**: en la prueba, 30 logins simultáneos dejaron pasar casi todos, y los 429 aparecieron con ráfagas mayores (15 de 150). La protección de la base la da la [concurrencia reservada de la Lambda](#conexiones-a-rds-y-límite-de-la-lambda), que responde **503** a lo que exceda 5 ejecuciones.

### Access logs

CloudWatch, grupo `/rutalimpia/api-gateway` (retención de 7 días), una línea JSON por petición: hora, `requestId`, IP, `routeKey`, status, latencia de la integración y error del authorizer. No incluye cabeceras ni cuerpos, pero la IP es un dato personal.

```bash
aws logs tail /rutalimpia/api-gateway --since 15m
```

En la práctica, las peticiones a rutas no declaradas (404) no quedaron registradas.

### Desplegar

Requisitos: el stack `rutalimpia-infra` y las Lambdas de `ms-autenticacion` desplegadas.

```bash
bash aws/desplegar-api.sh       # crea o actualiza rutalimpia-api y guarda API_URL
```

El script lee los ARN de las funciones desde los outputs de `ms-autenticacion-dev` y toma la red y el listener del ALB de los exports de `rutalimpia-infra`.

Para eliminarlo: `aws cloudformation delete-stack --stack-name rutalimpia-api`.

### Ejemplos

Desde la raíz del repositorio, con los usuarios de prueba (Pedro se convierte en conductor en la base de datos):

```bash
source aws/salidas.env
token() {
  curl -s -X POST "$API_URL/v1/auth/login" -H 'Content-Type: application/json' \
    -d "{\"email\":\"$1\",\"password\":\"clave123\"}" | sed -E 's/.*"token":"([^"]+)".*/\1/'
}

# Registro (201) y login
curl -i -X POST "$API_URL/v1/auth/registro" -H 'Content-Type: application/json' \
  -d '{"nombre":"Luis","email":"luis@prueba.cl","password":"clave123"}'
ANA=$(token ana@prueba.cl); PEDRO=$(token pedro@prueba.cl)

# Vecino: crear (202) y consultar
curl -i -X POST "$API_URL/v1/solicitudes" -H "Authorization: Bearer $ANA" \
  -H 'Content-Type: application/json' \
  -d '{"direccion":"Calle 1","tipoResiduo":"VIDRIO","horarioPreferido":"AM"}'
curl -s "$API_URL/v1/solicitudes" -H "Authorization: Bearer $ANA"

# Conductor: hojas, paradas y resultado
curl -s "$API_URL/v1/rutas/conductor/2/hojas" -H "Authorization: Bearer $PEDRO"
curl -s "$API_URL/v1/rutas/hojas/<hojaId>/paradas" -H "Authorization: Bearer $PEDRO"
curl -s -X PUT "$API_URL/v1/rutas/paradas/<paradaId>/resultado" -H "Authorization: Bearer $PEDRO" \
  -H 'Content-Type: application/json' -d '{"estado":"REALIZADA"}'

# Rechazos
curl -i -X POST "$API_URL/v1/solicitudes"                                     # 401: sin token
curl -i "$API_URL/v1/rutas/conductor/1/hojas" -H "Authorization: Bearer $ANA" # 403: rol
curl -i "$API_URL/v1/flota/camiones"                                          # 404: no publicada
```

## CI/CD

Cada repositorio tiene su pipeline en `.github/workflows/ci-cd.yml` (GitHub Actions) y una insignia con su estado. Todos despliegan en la cuenta del Learner Lab, con las credenciales que se cargan como secrets ([más abajo](#credenciales-del-learner-lab)): **solo funcionan con el lab encendido** y los secrets al día.

### Pipelines por repositorio

| Repositorio | Etapas | Despliega |
|---|---|---|
| `ms-flota`, `ms-solicitudes`, `ms-rutas` | `test` → `build-push` → `deploy` | Un servicio del Swarm |
| `ms-autenticacion` | `test` → `package` → `deploy-lambda` → `smoke`; y `test` → `build-push` → `deploy-swarm` | Las 2 Lambdas y el servicio del Swarm |
| `ms-asignacion` | `test` → `package` → `deploy` → `smoke` | La Lambda de asignación |
| `infraestructura` | `validate` → `provision-infra` → `provision-api` → `deploy-swarm` → `smoke` | CloudFormation, API Gateway y el stack del Swarm |

Los microservicios se disparan con un push a `main` (salvo que solo cambien archivos `.md`) o a mano (`workflow_dispatch`). Cada repositorio despliega de a uno: si llega otro push durante un despliegue, espera sin cancelarlo.

**Trazabilidad.** Las imágenes se etiquetan con el SHA completo del commit y llevan la etiqueta `org.opencontainers.image.revision`; ese tag es el que queda en SSM. Cada ejecución escribe un resumen (servicio, tag, commit, imagen desplegada y réplicas) y el entorno `dev` de GitHub muestra la URL del API. Para ver qué commit corre en el Swarm: `aws ssm get-parameter --name /rutalimpia/tag/flota`.

**Orden del primer despliegue.** `infraestructura` primero: los pipelines de los microservicios descargan de ahí los scripts de despliegue.

### Pipeline de infraestructura (IE5)

```
   push a main (aws/**, swarm/**, .github/**)  o  workflow_dispatch
                              │
                              ▼
        ┌──────────────────────────────────────────────┐
        │ validate                                     │
        │  cfn-lint y validate-template (infra, api)   │
        │  shellcheck de los .sh                       │
        │  docker compose config del stack             │
        └──────────────────────┬───────────────────────┘
                               ▼
        ┌──────────────────────────────────────────────┐
        │ provision-infra   aws/desplegar-infra.sh     │──► stack rutalimpia-infra
        │  EC2 (Swarm) · RDS · SQS + DLQ · ECR · ALB   │    (CloudFormation)
        └──────────────────────┬───────────────────────┘
                               ▼
        ┌──────────────────────────────────────────────┐
        │ provision-api     aws/desplegar-api.sh       │──► stack rutalimpia-api
        │  API Gateway · authorizer · VPC Link · logs  │    (CloudFormation)
        └──────────────────────┬───────────────────────┘
                               ▼
        ┌──────────────────────────────────────────────┐
        │ deploy-swarm      aws/swarm-desplegar.sh     │──► stack Docker Swarm
        │  versiones desde SSM (/rutalimpia/tag/*)     │    (por SSM, en rl-manager)
        └──────────────────────┬───────────────────────┘
                               ▼
        ┌──────────────────────────────────────────────┐
        │ smoke   3 target groups healthy              │
        │         /v1/flota/camiones → 404             │
        │         POST /v1/solicitudes sin token → 401 │
        │         login inválido → 401                 │
        └──────────────────────────────────────────────┘
```

| Etapa | Recursos que provisiona o configura | Por qué es IaC |
|---|---|---|
| `provision-infra` | Base de datos (RDS MySQL 8.4), cola SQS y su DLQ (`MaxReceiveCount` 60), repositorios ECR, 3 EC2 del Swarm, ALB interno, grupos de seguridad y outputs | `infra.yml` declara los recursos; CloudFormation calcula y aplica solo la diferencia |
| `provision-api` | API Gateway HTTP, authorizer Lambda, VPC Link, throttling y access logs | `api.yml` versionada; lee las Lambdas y la red desde los outputs de los otros stacks |
| `deploy-swarm` | Servicios, red overlay y secrets del Swarm en las EC2 | `docker-compose.yml` declarativo; las versiones salen de SSM |

- **Idempotente:** si nada cambió, no se modifica nada. La contraseña de RDS no se genera ni se imprime: el stack existente conserva la suya.
- **El mismo código en el equipo y en el runner:** los scripts de `aws/` son los de siempre; el pipeline solo los invoca. Eso permitió [reconstruir todo en otra cuenta](#reconstrucción-en-otra-cuenta) sin pasos manuales.
- **Seguridad en el pipeline:** el repositorio no guarda secretos ni credenciales. La contraseña de RDS y la clave JWT viven en Parameter Store y las credenciales de AWS en secrets de GitHub.

### Credenciales del Learner Lab

Cambian en cada sesión del lab. **Cada vez que lo inicies**, copia las credenciales a `~/.aws/credentials` (AWS Details > AWS CLI) y ejecuta:

```bash
bash aws/actualizar-credenciales-github.sh
```

Comprueba las credenciales, detecta si tu usuario de `gh` es administrador de la organización y crea o actualiza `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY` y `AWS_SESSION_TOKEN`: como secrets de la **organización** `RutaLimpia` (todos los repositorios) si eres admin; si no, en cada uno de los 6 repositorios. Los valores van por stdin y no se imprimen. Requiere `gh auth login` con el scope `admin:org`. Si un pipeline falla con `ExpiredToken` o `InvalidClientTokenId`, faltó este paso.

### Versiones por servicio

Cada servicio tiene su propia versión en el compose (`TAG_AUTENTICACION`, `TAG_SOLICITUDES`, `TAG_FLOTA`, `TAG_RUTAS`). La versión **desplegada** queda en Parameter Store, como `String` (no es un secreto):

| Parámetro | Contenido |
|---|---|
| `/rutalimpia/tag/autenticacion` | tag de la imagen en ejecución (el SHA del commit; `1.1` al inicio) |
| `/rutalimpia/tag/solicitudes`, `/rutalimpia/tag/flota`, `/rutalimpia/tag/rutas` | ídem |

- `swarm-actualizar-servicio.sh` lo escribe **solo si** la actualización terminó bien.
- `swarm-desplegar.sh` lo lee (dentro del manager, con el lock tomado) y despliega el stack con esas versiones: aplicar de nuevo el compose no revierte ningún servicio. Si el parámetro no existe, usa `TAG` o `1.1`.
- Si defines `TAG`, se fuerza en los 4 servicios y, al terminar, queda registrado en SSM.

### Actualizar un servicio

```bash
bash aws/swarm-actualizar-servicio.sh <servicio> <tag>      # autenticacion | solicitudes | flota | rutas
```

En `rl-manager`, por SSM:

1. Toma un lock (`flock` en `/var/lock/rutalimpia-deploy`): dos pipelines no despliegan a la vez. Espera hasta `ESPERA_LOCK` (900 s). El mismo lock lo usa `swarm-desplegar.sh`.
2. Inicia sesión en ECR con el rol de la instancia.
3. `docker service update --with-registry-auth --image <ECR>/rutalimpia/<servicio>:<tag>`, de a una réplica y con `start-first` (sin caída).
4. Espera a que converja. **Falla** si la actualización termina en rollback o queda en pausa.
5. Comprueba que `/actuator/health` responda `UP` en `127.0.0.1:<puerto>`.
6. Solo entonces guarda el tag en `/rutalimpia/tag/<servicio>`.

Si algo falla, Swarm revierte solo (`failure_action: rollback`), el script termina con error y el parámetro conserva la versión anterior.

### Escaneo de ECR

Cada imagen se escanea al subirla. El pipeline espera el resultado, lo resume por severidad en el resumen de la ejecución y muestra los hallazgos **CRITICAL como advertencia visible, sin bloquear**. Es una decisión consciente: en el laboratorio no hay otra forma de corregir una imagen base ajena al cambio, y bloquear dejaría sin despliegue por una vulnerabilidad que el commit no introdujo. En producción conviene bloquear los CRITICAL con corrección disponible.

Las imágenes ejecutan `apk upgrade` al construirse: la imagen base fijada por digest traía `zlib` y `openssl` con hallazgos que Alpine ya había corregido.

## Reconstrucción en otra cuenta

Toda la infraestructura se crea con los scripts y las plantillas de este repositorio, así que si la cuenta del laboratorio se desactiva se reconstruye en otra sin pasos manuales. Se hizo así tras la desactivación de la cuenta anterior.

**Antes de empezar**

1. Con las credenciales de la cuenta nueva: `aws sts get-caller-identity` (debe ser otra cuenta) y región `us-east-1`. La cuenta debe tener la VPC por defecto con subredes en `us-east-1a` y `us-east-1b`, el instance profile `LabInstanceProfile`, el rol `LabRole` y el key pair `vockey`.
2. **Apartar `aws/salidas.env`**: tiene las salidas de la cuenta anterior y los scripts lo leerían. `mv aws/salidas.env aws/salidas.env.cuenta-anterior`. Se conserva `aws/.secretos.env`: la contraseña de RDS y la clave JWT se reutilizan.
3. Docker en ejecución (para construir las imágenes) y los repositorios `ms-*` junto a este, actualizados.
4. Borrar las carpetas `.serverless/` locales, si existen: contienen datos de la cuenta anterior.

**Pasos, en este orden** (los stacks de las Lambdas y del API importan las salidas del anterior). Tiempos medidos:

| # | Paso | Tiempo |
|---|---|---|
| 1 | `bash aws/desplegar-infra.sh`: EC2, RDS, SQS y DLQ, ECR y ALB | 431 s |
| 2 | `bash aws/guardar-secretos.sh` | 16 s |
| 3 | `bash aws/swarm-iniciar.sh` | 80 s |
| 4 | `bash aws/swarm-secretos.sh` | 23 s |
| 5 | `TAG=1.1 bash aws/subir-imagenes.sh` | 224 s |
| 6 | `TAG=1.1 bash aws/swarm-desplegar.sh` (y `swarm-rebalancear.sh` si las réplicas no quedan repartidas por zona; esta vez no hizo falta) | 114 s |
| 7 | `ms-autenticacion`: `mvn package` y `npx serverless@3.38.0 deploy --stage dev`. Comprobar la concurrencia reservada: `aws lambda get-function-concurrency --function-name ms-autenticacion-dev-api` (debe ser 5) | 106 s + 395 s |
| 8 | `ms-asignacion`: `mvn package` y `npx serverless@3.38.0 deploy --stage dev` | 41 s + 109 s |
| 9 | `bash aws/desplegar-api.sh`: imprime la URL nueva del API y la guarda como `API_URL` en `aws/salidas.env` | 199 s |
| 10 | Borrar `ms-autenticacion/.serverless` y `ms-asignacion/.serverless`: contienen la contraseña de la base y la clave JWT | — |

**Total: 1.738 s (≈ 29 min)**, con `mvn package` ejecutando los tests. Los pasos 1 (RDS), 7 (VPC y Lambda) y 9 (VPC Link) son los más lentos.

Al terminar, `bash aws/actualizar-credenciales-github.sh` apunta los pipelines a la cuenta nueva (ver [CI/CD](#cicd)); `swarm-desplegar.sh` crea los parámetros `/rutalimpia/tag/*`.

**Qué se pierde:** solo los datos de RDS (usuarios, solicitudes, camiones, hojas de ruta y paradas), que se vuelven a crear. Las imágenes se reconstruyen desde el código (paso 5) y la contraseña y la clave JWT se reutilizan. La URL del API cambia: la vigente queda en `API_URL`.

**Datos de prueba:** registrar los usuarios por `POST /v1/auth/registro`, pasar al conductor a `CONDUCTOR` por SQL (no hay endpoint) y crear el camión con `POST /v1/flota/camiones` desde `rl-manager` (el servicio de flota no se publica en el API Gateway).
