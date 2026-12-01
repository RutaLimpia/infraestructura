# Guía de despliegue en AWS - RutaLimpia

**Para quién:** el equipo que despliega y opera RutaLimpia, y quien evalúa el proyecto. Describe lo que está desplegado hoy y cómo reproducirlo, con los scripts que existen en este repositorio.

**Entorno:** AWS Academy Learner Lab, región `us-east-1`. Última actualización: 1 de diciembre de 2026.

**Esta guía no repite el [README](README.md).** El README tiene el detalle y las decisiones técnicas de cada pieza (Swarm, CloudFormation, API Gateway, CI/CD). Aquí está el recorrido para desplegar, operar y resolver problemas, con enlaces al README donde hace falta más detalle.

## Índice

- [0. Requisitos](#0-requisitos)
- [1. Arquitectura actual](#1-arquitectura-actual)
- [2. Dos formas de desplegar](#2-dos-formas-de-desplegar)
- [3. Paso a paso manual desde cero](#3-paso-a-paso-manual-desde-cero)
- [4. CI/CD](#4-cicd)
- [5. Operación del Swarm](#5-operación-del-swarm)
- [6. Pruebas de humo](#6-pruebas-de-humo)
- [7. Seguridad](#7-seguridad)
- [8. Costos, apagado y reinicio del lab](#8-costos-apagado-y-reinicio-del-lab)
- [9. Reconstrucción en otra cuenta y eliminación de todo](#9-reconstrucción-en-otra-cuenta-y-eliminación-de-todo)
- [10. Problemas conocidos](#10-problemas-conocidos)
- [11. Decisiones técnicas](#11-decisiones-técnicas)

---

## 0. Requisitos

### 0.1 Herramientas

| Herramienta | Para qué | Comprobar |
|---|---|---|
| AWS CLI v2 | Todos los scripts de `aws/` | `aws --version` |
| Docker Desktop | Construir las imágenes y empaquetar las Lambdas (también hace de Maven) | `docker version` |
| Git Bash | Ejecutar los scripts (ver la advertencia de abajo) | `bash --version` |
| GitHub CLI (`gh`) | Credenciales de los pipelines y seguimiento de ejecuciones | `gh --version` |
| Node.js 18 o superior | `npx serverless@3.38.0` | `node --version` |
| JDK 21 y Maven (opcional) | `mvn package` sin Docker | `mvn -v` |

> **Windows: los scripts se ejecutan en Git Bash, no en cmd.** En cmd o PowerShell, `bash` abre WSL (si está instalado), que no tiene tus credenciales ni tus herramientas. Abre **Git Bash** y comprueba que `which aws` y `docker version` responden ahí.

Los repositorios `ms-*` deben estar clonados **junto a** `infraestructura` (los scripts los buscan en `../ms-*`):

```bash
gh repo clone RutaLimpia/infraestructura
for r in ms-autenticacion ms-solicitudes ms-flota ms-rutas ms-asignacion; do gh repo clone RutaLimpia/$r; done
```

### 0.2 Acceso al Learner Lab

1. Inicia el lab y abre **AWS Details → AWS CLI**.
2. Copia las tres claves en `~/.aws/credentials`, perfil `default`:

   ```ini
   [default]
   aws_access_key_id=...
   aws_secret_access_key=...
   aws_session_token=...
   ```

3. Región `us-east-1`: `aws configure set region us-east-1` (o `export AWS_REGION=us-east-1`).
4. Comprueba la cuenta:

   ```bash
   aws sts get-caller-identity
   ```

5. **Cada vez que inicies una sesión del lab**, sube las credenciales nuevas a los pipelines:

   ```bash
   gh auth login                                  # una sola vez; necesita el scope admin:org
   bash aws/actualizar-credenciales-github.sh     # desde infraestructura/
   ```

   Las credenciales del lab cambian en cada sesión. El script las verifica y las carga como secrets de la organización `RutaLimpia` (o de cada repositorio, si no eres administrador). Sin este paso, todos los pipelines fallan con `ExpiredToken`. Detalle en [CI/CD → Credenciales del Learner Lab](README.md#credenciales-del-learner-lab).

**Nunca** subas credenciales al repositorio. El archivo `aws/.secretos.env` (contraseña de RDS y clave JWT) está en `.gitignore`.

### 0.3 Qué debe permitir la cuenta

CloudFormation, EC2, RDS, SQS, ECR, Elastic Load Balancing, API Gateway, Lambda, CloudWatch Logs y Systems Manager (Parameter Store y Run Command). Además: la VPC por defecto con subredes en `us-east-1a` y `us-east-1b`, el instance profile `LabInstanceProfile`, el rol `LabRole` y el key pair `vockey`. Si falta algo, `aws/desplegar-infra.sh` se detiene y lo indica.

---

## 1. Arquitectura actual

```
              Vecino (app)                    Conductor (app)
                    └───────────────┬───────────────┘
                                    │ HTTPS
                                    ▼
        ┌──────────────────────────────────────────────────┐
        │  API Gateway (HTTP API) rutalimpia-api           │   throttling · access logs
        └───┬──────────────────┬───────────────────────┬───┘
            │ /v1/auth/*       │ rutas protegidas      │ cada ruta protegida
            │ (sin token)      │ (solicitudes, rutas)  └─► Lambda authorizer
            │                  │                           (valida JWT y rol)
  ┌─────────┼──────────────────┼──────────  VPC por defecto (sin NAT)  ───────────────────────┐
  │         ▼                  ▼                                                              │
  │  Lambda autenticación   VPC Link ──► ALB interno ──► Docker Swarm, 3 EC2                  │
  │  (api, reservada 5)                  :8082 :8083     rl-manager  (us-east-1a)             │
  │         │                            :8084           rl-worker-1 (us-east-1b)             │
  │         │ JDBC                           ▲           rl-worker-2 (us-east-1a)             │
  │         ▼                                │           servicios: solicitudes, flota,       │
  │  RDS MySQL 8.4 ◄──────── JDBC ───────────┼────────── rutas y autenticacion                │
  │  db_autenticacion, db_solicitudes,       │                                                │
  │  db_flota, db_rutas                      │ reservar camión · crear hoja · actualizar      │
  │                                          │ estado                                         │
  │                                  Lambda asignación (trigger SQS, lote de 1)               │
  └───────────────────────────────────────────▲───────────────────────────────────────────────┘
                                              │ dispara
   solicitudes ──publica──► SQS asignación ───┘            SQS DLQ (tras 60 intentos)

   ECR (imágenes :SHA) · SSM Parameter Store (secretos y versiones)
   GitHub Actions ──► ECR · SSM Run Command (deploy en el Swarm) · CloudFormation · Serverless
```

El diagrama completo, pensado para presentar, está en [Solucion_Caso02_RutaLimpia_v3.drawio](Solucion_Caso02_RutaLimpia_v3.drawio) (se abre en [draw.io](https://app.diagrams.net)). El v2 se conserva como historial.

**Flujo.** El vecino crea una solicitud y recibe un `202` con su folio al instante. `solicitudes` publica un mensaje en SQS; la Lambda de asignación lo consume, reserva un camión en `flota` y crea la hoja de ruta en `rutas`, ambos a través del ALB. Si no hay camión con capacidad, el mensaje vuelve a la cola cada 60 s y, tras 60 intentos, pasa a la DLQ. El conductor consulta su hoja y registra el resultado en `rutas`, que libera el camión en `flota` y avisa a `solicitudes`.

**Rutas internas, no publicadas en API Gateway** (responden 404 desde internet): `/v1/flota/*`, `POST /v1/rutas/hojas`, `POST /v1/rutas/paradas`, `PUT` y `GET /v1/solicitudes/{id}/estado`. Las llaman la Lambda de asignación y los propios microservicios por la red privada.

### Componentes

| Componente | Dónde corre | Qué lo crea |
|---|---|---|
| API Gateway (HTTP API), VPC Link, throttling y access logs | Servicio gestionado | `aws/api.yml`, con `aws/desplegar-api.sh` (stack `rutalimpia-api`) |
| Lambda authorizer | Lambda, fuera de la VPC | `ms-autenticacion/serverless.yml`, con `serverless deploy` |
| Lambda de autenticación (`api`), concurrencia reservada 5 | Lambda, dentro de la VPC | `ms-autenticacion/serverless.yml` (stack `ms-autenticacion-dev`) |
| Lambda de asignación | Lambda, dentro de la VPC, con trigger SQS | `ms-asignacion/serverless.yml` (stack `ms-asignacion-dev`) |
| ALB interno (HTTP 80, 3 target groups) | VPC por defecto | `aws/infra.yml` |
| 3 EC2 `t3.medium`: `rl-manager`, `rl-worker-1`, `rl-worker-2` | VPC por defecto, zonas a y b | `aws/infra.yml` (instancias) |
| Clúster Docker Swarm | Las 3 EC2 | `aws/swarm-iniciar.sh` |
| Servicios `autenticacion`, `solicitudes`, `flota`, `rutas` | Swarm (1, 2, 2 y 2 réplicas) | `swarm/docker-compose.yml`, con `aws/swarm-desplegar.sh` y los pipelines |
| RDS MySQL 8.4 (`db.t3.micro`), 4 bases | Privada, una zona | `aws/infra.yml` |
| SQS `rutalimpia-asignacion` y su DLQ (`maxReceiveCount` 60) | Servicio gestionado | `aws/infra.yml` |
| 4 repositorios ECR (`rutalimpia/<servicio>`) | Servicio gestionado | `aws/infra.yml`; imágenes con `aws/subir-imagenes.sh` o el pipeline |
| Secretos: contraseña de RDS y clave JWT | SSM Parameter Store (`SecureString`) y Docker secrets en el Swarm | `aws/guardar-secretos.sh` y `aws/swarm-secretos.sh` |
| Versión desplegada de cada servicio | SSM (`/rutalimpia/tag/<servicio>`) | `aws/swarm-actualizar-servicio.sh` y `aws/swarm-desplegar.sh` |
| Pipelines | GitHub Actions | `.github/workflows/ci-cd.yml` en cada uno de los 6 repositorios |

---

## 2. Dos formas de desplegar

| | Automática (pipelines) | Manual (scripts) |
|---|---|---|
| Cuándo | Cada `push` a `main` | Primera vez, reconstrucción o depuración |
| Qué hace | Valida, prueba, construye, sube a ECR y despliega solo lo que cambió | Todo el recorrido, paso a paso |
| Requiere | Lab encendido y credenciales al día en GitHub | Lab encendido y credenciales en `~/.aws/credentials` |
| Dónde | GitHub Actions | Tu equipo (Git Bash) |

**Automática.** El pipeline de `infraestructura` (`validate` → `provision-infra` → `provision-api` → `deploy-swarm` → `smoke`) aprovisiona y actualiza la infraestructura como código; los pipelines de cada microservicio despliegan su servicio. Es **idempotente**: si nada cambió, no modifica nada. Ver [CI/CD](#4-cicd).

> **Límite importante:** los pipelines actualizan un entorno **que ya existe**. La primera vez (o tras eliminar todo) hay que seguir el [paso a paso manual](#3-paso-a-paso-manual-desde-cero): el Swarm debe estar iniciado, los secretos guardados, las imágenes en ECR y las Lambdas desplegadas, y en un pipeline `desplegar-infra.sh` nunca genera la contraseña de RDS (falla si el stack no existe).

**Manual.** Los scripts de `aws/` no hacen preguntas (salvo `eliminar-infra.sh`, que pide confirmar). Se pueden repetir: lo que ya está hecho se conserva o solo se informa.

**Entorno local.** El mismo `docker-compose.yml` funciona en un Swarm de un solo nodo con MySQL en un contenedor. Ver [Docker Swarm → Inicio rápido local](README.md#inicio-rápido-local).

---

## 3. Paso a paso manual desde cero

Todos los comandos se ejecutan en **Git Bash**, desde la raíz de `infraestructura/`, con las credenciales del lab vigentes.

**Antes de empezar**

```bash
aws sts get-caller-identity          # la cuenta correcta
docker version                       # Docker Desktop encendido (hace falta en los pasos 5, 7 y 8)
```

Si usas otra cuenta, aparta primero `aws/salidas.env` (ver [sección 9](#9-reconstrucción-en-otra-cuenta-y-eliminación-de-todo)).

**Tiempos medidos** en la reconstrucción del 1 de diciembre de 2026 (cuenta nueva, desde cero): **1.738 s ≈ 29 min**, con `mvn package` ejecutando los tests.

| # | Comando | Qué hace | Tiempo |
|---|---|---|---|
| 1 | `bash aws/desplegar-infra.sh` | Stack `rutalimpia-infra`: 3 EC2, RDS, SQS y DLQ, ECR, ALB y grupos de seguridad. Genera la contraseña de RDS en `aws/.secretos.env` y guarda las salidas en `aws/salidas.env` | 431 s |
| 2 | `bash aws/guardar-secretos.sh` | Contraseña de RDS y clave JWT en SSM, como `SecureString` | 16 s |
| 3 | `bash aws/swarm-iniciar.sh` | `swarm init` en el manager, une los 2 workers y etiqueta cada nodo con su zona | 80 s |
| 4 | `bash aws/swarm-secretos.sh` | Crea los Docker secrets desde SSM, dentro del manager | 23 s |
| 5 | `TAG=1.1 bash aws/subir-imagenes.sh` | Construye las 4 imágenes (`linux/amd64`) y las sube a ECR | 224 s |
| 6 | `TAG=1.1 bash aws/swarm-desplegar.sh` | Despliega el stack con las 4 imágenes y espera las réplicas. Crea `/rutalimpia/tag/*` | 114 s |
| 7 | Lambda de autenticación (abajo) | `mvn package` y `serverless deploy` | 106 s + 395 s |
| 8 | Lambda de asignación (abajo) | `mvn package` y `serverless deploy` | 41 s + 109 s |
| 9 | `bash aws/desplegar-api.sh` | Stack `rutalimpia-api`; imprime la URL pública y la guarda como `API_URL` | 199 s |
| 10 | Borrar `ms-autenticacion/.serverless` y `ms-asignacion/.serverless` | Contienen la contraseña de la base y la clave JWT | — |

Los pasos más lentos son el 1 (RDS), el 7 (VPC y Lambda) y el 9 (VPC Link).

El paso 6 no rebalancea las réplicas entre zonas. Si `bash aws/swarm-estado.sh` muestra las 2 réplicas de un servicio en el mismo nodo, ejecuta `bash aws/swarm-rebalancear.sh` (o repite el paso 6 con `--rebalancear`). Esta vez no hizo falta.

### Pasos 7 y 8: las Lambdas

`mvn package` puede ejecutarse con tu Maven o con Docker (con `MSYS_NO_PATHCONV=1`, para que Git Bash no convierta las rutas):

```bash
# Autenticación (el pom está en la subcarpeta autenticacion/)
MSYS_NO_PATHCONV=1 docker run --rm -v "$PWD/../ms-autenticacion/autenticacion":/w -w /w \
  maven:3.9-eclipse-temurin-21 mvn -B package
cd ../ms-autenticacion && npx --yes serverless@3.38.0 deploy --stage dev && cd ../infraestructura

# Comprobar la concurrencia reservada (debe ser 5)
aws lambda get-function-concurrency --function-name ms-autenticacion-dev-api

# Asignación
MSYS_NO_PATHCONV=1 docker run --rm -v "$PWD/../ms-asignacion":/w -w /w \
  maven:3.9-eclipse-temurin-21 mvn -B package
cd ../ms-asignacion && npx --yes serverless@3.38.0 deploy --stage dev && cd ../infraestructura
```

Serverless lee la contraseña de la base y la clave JWT desde SSM (`${ssm:/rutalimpia/...}`): por eso el paso 2 va antes. La red, el ALB y la cola salen de los outputs del stack `rutalimpia-infra`: por eso el paso 1 va antes.

### Datos de prueba

La base de datos nueva está vacía. Hace falta un vecino, un conductor y un camión.

**1. Usuarios.** Se registran por la API pública. El primer registro tiene el uid 1, el segundo el 2:

```bash
source aws/salidas.env
for u in "Ana:ana" "Pedro:pedro" "Marta:marta"; do
  curl -s -X POST "$API_URL/v1/auth/registro" -H 'Content-Type: application/json' \
    -d "{\"nombre\":\"${u%%:*}\",\"email\":\"${u##*:}@prueba.cl\",\"password\":\"clave123\"}"; echo
done
```

Anota los `id` de la respuesta. En este despliegue: **Ana = 1** (vecina), **Pedro = 2**, **Marta = 3**. Todos entran como `VECINO`.

**2. Pedro, conductor.** No hay endpoint para cambiar el rol: se hace por SQL, desde `rl-manager` (RDS no es accesible desde internet). La contraseña se lee de SSM **dentro** del manager: no viaja en el comando.

```bash
source aws/salidas.env
bash aws/swarm-comando.sh "export MYSQL_PWD=\$(aws ssm get-parameter --name /rutalimpia/db-password --with-decryption --query Parameter.Value --output text); docker run --rm -e MYSQL_PWD mysql:8.4 mysql -h $RDS_ENDPOINT -u admin db_autenticacion -e \"UPDATE usuarios SET rol='CONDUCTOR' WHERE email='pedro@prueba.cl'; SELECT id,email,rol FROM usuarios ORDER BY id;\""
```

La primera vez, `docker run` descarga la imagen `mysql:8.4`. Si el comando se corta antes de mostrar la tabla, es solo la salida de la descarga: repite el comando. Pedro debe aparecer como `CONDUCTOR`. Su token anterior sigue siendo `VECINO`: tiene que volver a iniciar sesión.

**3. Camión.** El servicio de flota no está publicado en API Gateway, así que se crea desde `rl-manager`. `conductorId` es el uid de Pedro:

```bash
bash aws/swarm-comando.sh "curl -s -m 10 -w '\nHTTP %{http_code}\n' -X POST http://127.0.0.1:8083/v1/flota/camiones -H 'Content-Type: application/json' -d '{\"patente\":\"RL-0001\",\"capacidad\":2,\"conductorId\":2,\"disponible\":true}'"
```

Debe responder `HTTP 200` con el camión (`asignados` en 0). Con esto, la [prueba de humo](#6-pruebas-de-humo) ya puede ejecutarse.

---

## 4. CI/CD

Cada repositorio tiene su pipeline en `.github/workflows/ci-cd.yml` y una insignia con su estado. Todos despliegan en la cuenta del Learner Lab con las credenciales de los secrets de la organización: **solo funcionan con el lab encendido** y los secrets al día.

### Qué hace cada pipeline

| Repositorio | Etapas | Despliega |
|---|---|---|
| `infraestructura` | `validate` → `provision-infra` → `provision-api` → `deploy-swarm` → `smoke` | CloudFormation (`rutalimpia-infra` y `rutalimpia-api`) y el stack del Swarm |
| `ms-flota`, `ms-solicitudes`, `ms-rutas` | `test` → `build-push` → `deploy` | Un servicio del Swarm |
| `ms-autenticacion` | `test` → `package` → `deploy-lambda` → `smoke`; y `test` → `build-push` → `deploy-swarm` | Las 2 Lambdas y el servicio del Swarm |
| `ms-asignacion` | `test` → `package` → `deploy` → `smoke` | La Lambda de asignación |

- **`validate`** (infraestructura): `cfn-lint`, `validate-template`, `shellcheck` de todos los `.sh` y `docker compose config`. Nada se despliega si falla.
- **`build-push`**: construye la imagen, la sube a ECR con el SHA del commit y espera el escaneo. Los hallazgos CRITICAL salen como advertencia y no bloquean ([por qué](README.md#escaneo-de-ecr)).
- **`deploy`**: `aws/swarm-actualizar-servicio.sh <servicio> <SHA>` actualiza un solo servicio, de a una réplica, sin caída; comprueba `/actuator/health`; si algo falla, Swarm revierte solo.
- **`smoke`**: una petición por chequeo (target groups sanos, 401, 404, Lambda activa). Sin ráfagas.

Los diagramas de cada etapa y la tabla de IaC están en [README → CI/CD](README.md#cicd).

### Desplegar un cambio

1. Con el lab encendido y las credenciales al día (sección 0.2), haz `push` a `main` del repositorio que cambiaste. Un cambio solo en archivos `.md` no dispara el pipeline de un microservicio; en `infraestructura` se dispara con cambios en `aws/**`, `swarm/**` o `.github/**`.
2. Sigue la ejecución en la pestaña **Actions**, o en la terminal:

   ```bash
   gh run list -R RutaLimpia/ms-flota --limit 3
   gh run watch <id> -R RutaLimpia/ms-flota --exit-status
   ```

3. Cada ejecución escribe un **resumen** (servicio, tag, commit, imagen desplegada y réplicas) y el entorno `dev` de GitHub muestra la URL del API.

Orden del primer despliegue: `infraestructura` primero, porque los pipelines de los microservicios descargan de su `main` los scripts de despliegue. Cada repositorio despliega de a uno: si llega otro push durante un despliegue, espera sin cancelarlo.

**Tiempos medidos** (1 de diciembre de 2026):

| Repositorio | Total | Detalle |
|---|---|---|
| `infraestructura` | 145 s | validar 22 · infraestructura 23 · API 20 · Swarm 40 · smoke 25 |
| `ms-flota` | 387 s | test 52 · build/push 153 · deploy 173 |
| `ms-solicitudes` | 304 s | test 32 · build/push 91 · deploy 171 |
| `ms-rutas` | 374 s | test 54 · build/push 142 · deploy 169 |
| `ms-autenticacion` | 320 s | test 57 · empaquetar 19 · Lambdas 63 · smoke 18 · build/push 173 · deploy Swarm 137 |
| `ms-asignacion` | 121 s | test 29 · empaquetar 17 · deploy 56 · smoke 8 |

**Del push al servicio nuevo.** Prueba con `ms-flota`: del `push` a que las 2 réplicas respondieran con el commit nuevo pasaron **unos 5 min 30 s** (el pipeline arrancó 53 s después del push y duró 4 min 34 s).

### Trazabilidad: SHA y SSM

El mismo SHA recorre todo el camino:

| Dónde | Qué se ve |
|---|---|
| Commit en GitHub | El SHA completo |
| Imagen en ECR | Tag `<SHA>` (y `latest`); etiqueta OCI `org.opencontainers.image.revision` |
| Swarm | `docker service ls` muestra la imagen `…/rutalimpia/<servicio>:<SHA>` |
| SSM | `/rutalimpia/tag/<servicio>` = `<SHA>`: la versión desplegada de cada servicio |
| Resumen de la ejecución | Servicio, tag, commit, imagen y réplicas |

```bash
aws ssm get-parameters-by-path --path /rutalimpia/tag --query 'Parameters[].[Name,Value]' --output text
bash aws/swarm-comando.sh "docker service ls"
```

El parámetro se escribe **solo** si la actualización terminó bien. Por eso `swarm-desplegar.sh` (que lee esos parámetros) nunca revierte un servicio a una versión antigua. Detalle en [Versiones por servicio](README.md#versiones-por-servicio).

### Re-ejecutar un pipeline fallido

1. Mira por qué falló:

   ```bash
   gh run list -R RutaLimpia/<repo> --limit 5
   gh run view <id> -R RutaLimpia/<repo> --log-failed
   ```

2. Si es `ExpiredToken` o `InvalidClientTokenId`: copia las credenciales nuevas a `~/.aws/credentials` y ejecuta `bash aws/actualizar-credenciales-github.sh`. Un re-run usa los secrets **actuales**. Si el error persiste, mira el [problema 1 de la sección 10](#10-problemas-conocidos).
3. Re-ejecuta solo los jobs fallidos, o lanza el pipeline a mano (todos tienen `workflow_dispatch`):

   ```bash
   gh run rerun <id> -R RutaLimpia/<repo> --failed
   gh workflow run ci-cd.yml -R RutaLimpia/<repo>
   ```

---

## 5. Operación del Swarm

Todo se opera desde tu equipo con **SSM Run Command**; no hay SSH. `aws/swarm-comando.sh "<comando>"` ejecuta cualquier comando en `rl-manager` (el texto queda en el historial de SSM: sin secretos; la salida se corta en 24.000 caracteres).

**Estado**

```bash
bash aws/swarm-estado.sh                                   # nodos, servicios, tareas por nodo y target groups
bash aws/swarm-comando.sh "docker service ls"
bash aws/swarm-comando.sh "docker service logs --tail 50 rutalimpia_solicitudes"
bash aws/swarm-comando.sh "curl -s http://127.0.0.1:8082/actuator/health"
```

Usa `127.0.0.1` y no `localhost` ([problema 6](#10-problemas-conocidos)).

**Escalar**

```bash
TIMEOUT=600 bash aws/swarm-comando.sh "docker service scale rutalimpia_solicitudes=4"
```

- Cada réplica usa hasta 5 conexiones de RDS (`DB_POOL_SIZE=5`) y `db.t3.micro` admite 61: antes de escalar, revisa la [cuenta de conexiones](README.md#conexiones-a-rds-y-límite-de-la-lambda).
- Un `swarm-desplegar.sh` posterior vuelve al número de réplicas del `docker-compose.yml`. Para que el cambio sea permanente, edita el compose.

**Actualizar un servicio**

```bash
bash aws/swarm-actualizar-servicio.sh <servicio> <tag>     # autenticacion | solicitudes | flota | rutas
```

Es lo que usan los pipelines: toma un lock, entra a ECR, actualiza de a una réplica con `start-first`, espera, comprueba la salud y guarda el tag en SSM. Un tag que no existe en ECR falla de inmediato, sin tocar el servicio ([detalle](README.md#actualizar-un-servicio)).

**Volver a una versión anterior.** Actualiza al tag anterior con el mismo script (los 10 últimos tags están en ECR):

```bash
bash aws/swarm-actualizar-servicio.sh flota <SHA-anterior>
```

Así el parámetro de SSM queda en la versión que corre. `docker service rollback` también revierte la tarea, pero deja en SSM el tag malo y el siguiente `swarm-desplegar.sh` lo volvería a aplicar.

**Rebalancear.** Con `start-first`, las réplicas de un servicio pueden quedar en la misma zona, y Swarm no rebalancea solo cuando un nodo vuelve.

```bash
bash aws/swarm-rebalancear.sh            # reparte entre zonas los servicios con réplicas juntas
bash aws/swarm-desplegar.sh --rebalancear
```

Reinicia servicios (baja a 1 réplica y sube otra vez): no se ejecuta en cada despliegue. Úsalo cuando `swarm-estado.sh` muestre las réplicas juntas ([por qué](README.md#reparto-entre-zonas-placement)).

**Añadir un nodo worker.** Se copia el recurso `Worker2` de `aws/infra.yml` como `Worker3` (nombre `rl-worker-3`, `SwarmRole: worker`), se agrega a los 3 target groups y se ejecuta `bash aws/desplegar-infra.sh` y luego `bash aws/swarm-iniciar.sh`, que lo une y le pone su zona. Las tareas no se mueven solas: `docker service update --force rutalimpia_<servicio>`. Pasos completos y cómo retirarlo: [Añadir un nodo worker en AWS](README.md#añadir-un-nodo-worker-en-aws).

**Añadir un nodo manager.** Se promueve un worker: `bash aws/swarm-comando.sh "docker node promote rl-worker-1 rl-worker-2"`. Se pasa de 1 a **3** managers, nunca a 2 (con 2, la caída de uno deja el clúster sin quórum). Ver [Añadir un nodo manager en AWS](README.md#añadir-un-nodo-manager-en-aws) y [Un manager y dos workers](README.md#un-manager-y-dos-workers).

**Reprocesar la DLQ.** Una solicitud sin camión se reintenta cada 60 s durante unos 60 intentos (cerca de 1 hora) y luego pasa a la DLQ, donde se conserva 14 días. Para devolver esos mensajes a la cola de asignación (por ejemplo, después de registrar un camión):

```bash
bash aws/dlq-reprocesar.sh
```

Un mensaje devuelto reinicia su cuenta de intentos ([detalle](README.md#espera-de-solicitudes-sin-camión-maxreceivecount)).

**Rotar secretos.** Con interrupción del servicio, en este orden:

```bash
bash aws/swarm-comando.sh 'docker stack rm rutalimpia'      # 1. quitar el stack
# 2. poner la contraseña nueva en aws/.secretos.env
bash aws/desplegar-infra.sh                                  # 3. la cambia en RDS
bash aws/guardar-secretos.sh                                 # 4. la guarda en SSM
bash aws/swarm-secretos.sh --rotar                           # 5. recrea los Docker secrets
bash aws/swarm-desplegar.sh                                  # 6. vuelve a desplegar
```

La clave JWT también está en las Lambdas: tras rotarla, vuelve a ejecutar `serverless deploy` de `ms-autenticacion`. Para el token de unión de workers: `docker swarm join-token --rotate worker` en el manager (descartando la salida) y `bash aws/swarm-iniciar.sh` ([detalle](README.md#manejo-de-secretos)).

---

## 6. Pruebas de humo

Pocas peticiones, una por chequeo. **No hagas pruebas de carga ni ráfagas** (ver el [problema 8](#10-problemas-conocidos)). Prerrequisito: los [datos de prueba](#datos-de-prueba) de la sección 3.

```bash
source aws/salidas.env
J='Content-Type: application/json'
codigo() { curl -s -o /dev/null -w '%{http_code}' "$@"; }
login() { curl -s -X POST "$API_URL/v1/auth/login" -H "$J" \
  -d "{\"email\":\"$1\",\"password\":\"clave123\"}" | sed -E 's/.*"token":"([^"]+)".*/\1/'; }
ANA=$(login ana@prueba.cl); sleep 1; PEDRO=$(login pedro@prueba.cl)     # un login por usuario
```

### Rechazos esperados

| Prueba | Comando | Esperado |
|---|---|---|
| Sin token | `codigo -X POST "$API_URL/v1/solicitudes" -H "$J" -d '{}'` | **401** |
| Rol incorrecto (el conductor crea una solicitud) | `codigo -X POST "$API_URL/v1/solicitudes" -H "$J" -H "Authorization: Bearer $PEDRO" -d '{}'` | **403** |
| Rol incorrecto (el vecino pide rutas) | `codigo "$API_URL/v1/rutas/conductor/1/hojas" -H "Authorization: Bearer $ANA"` | **403** |
| Ruta interna no publicada | `codigo "$API_URL/v1/flota/camiones"` | **404** |
| Login inválido | `codigo -X POST "$API_URL/v1/auth/login" -H "$J" -d '{"email":"nadie@prueba.cl","password":"mala"}'` | **401** |

### Flujo completo: Ana → ASIGNADA → Pedro REALIZADA → Ana REALIZADA

```bash
# 1. Ana crea la solicitud: 202 con folio y estado PENDIENTE
curl -s -w '\nHTTP %{http_code}\n' -X POST "$API_URL/v1/solicitudes" -H "$J" -H "Authorization: Bearer $ANA" \
  -d '{"direccion":"Calle 1","tipoResiduo":"VIDRIO","horarioPreferido":"AM"}'

# 2. Espera un poco (la asignación tarda ~6 s con la Lambda en frío) y mira la lista de Ana
sleep 15
curl -s "$API_URL/v1/solicitudes" -H "Authorization: Bearer $ANA"          # estado ASIGNADA; anota el id

# 3. Pedro ve su hoja y sus paradas (el conductorId es su uid, 2)
curl -s "$API_URL/v1/rutas/conductor/2/hojas" -H "Authorization: Bearer $PEDRO"               # anota el id de la hoja
curl -s "$API_URL/v1/rutas/hojas/<hojaId>/paradas" -H "Authorization: Bearer $PEDRO"          # la parada PENDIENTE

# 4. Pedro registra el resultado: 200 con camionLiberado: true
curl -s -w '\nHTTP %{http_code}\n' -X PUT "$API_URL/v1/rutas/paradas/<paradaId>/resultado" \
  -H "$J" -H "Authorization: Bearer $PEDRO" -d '{"estado":"REALIZADA"}'

# 5. Ana ve su solicitud REALIZADA
curl -s "$API_URL/v1/solicitudes/<id>" -H "Authorization: Bearer $ANA"
```

El flujo del 1 de diciembre dio: `202` → `ASIGNADA` (≈ 6 s) → `200` con `camionLiberado: true` → `REALIZADA`.

### Comprobaciones de la infraestructura

```bash
bash aws/swarm-estado.sh                                                      # servicios 2/2 (1/1) y target groups healthy
aws lambda get-function-concurrency --function-name ms-autenticacion-dev-api  # ReservedConcurrentExecutions: 5
bash aws/swarm-comando.sh "curl -s http://127.0.0.1:8083/v1/flota/version"    # commit que corre en flota (ver CI/CD)
```

Los logs de las Lambdas están en CloudWatch. En Git Bash, los nombres que empiezan con `/` necesitan `MSYS_NO_PATHCONV=1` ([problema 2](#10-problemas-conocidos)):

```bash
MSYS_NO_PATHCONV=1 aws logs tail /aws/lambda/ms-asignacion-dev-asignar --since 15m
MSYS_NO_PATHCONV=1 aws logs tail /rutalimpia/api-gateway --since 15m
```

---

## 7. Seguridad

Cada punto tiene su detalle en el README; aquí, lo que importa y dónde comprobarlo.

**Secretos**

- La contraseña de RDS y la clave JWT viven en SSM Parameter Store (`SecureString`) y en el Swarm como **Docker secrets** (archivos en memoria en `/run/secrets/`). No están en el repositorio, en las imágenes ni en `docker service inspect`.
- Ningún script imprime un secreto, y los comandos remotos solo llevan **nombres** de parámetros: cada nodo lee el valor con su rol. La clave JWT solo la recibe el servicio `autenticacion`.
- Las credenciales de AWS de los pipelines son secrets de la organización en GitHub; los pipelines no guardan nada más.
- **Límite aceptado del lab:** las Lambdas de autenticación llevan la contraseña de la base y la clave JWT como variables de entorno (cifradas en reposo, visibles en la consola) y en la plantilla de CloudFormation. La carpeta `.serverless/` las contiene: no la compartas ni la subas. Todo lo que use `LabRole` puede leer los parámetros de SSM. [Detalle](README.md#manejo-de-secretos).

**Security groups** ([detalle](README.md#qué-crea-la-plantilla))

| Grupo | Entrada | Origen |
|---|---|---|
| `sg-alb` | 80/tcp | `sg-lambda` y `sg-vpclink` |
| `sg-swarm` | 8081-8084/tcp | `sg-alb` |
| `sg-swarm` | 2377/tcp, 7946/tcp y udp, 4789/udp | `sg-swarm` (entre nodos) |
| `sg-rds` | 3306/tcp | `sg-swarm` y `sg-lambda` |
| `sg-lambda`, `sg-vpclink` | ninguna | — |

No hay SSH (puerto 22 cerrado): el acceso es por SSM. El ALB es interno y RDS no es público: ningún microservicio es alcanzable desde internet.

**Authorizer y cabeceras** ([detalle](README.md#authorizer-jwt-y-rol-por-ruta))

- Sin `Authorization`, API Gateway responde **401** sin invocar nada. Con token inválido o con un rol que no corresponde a la ruta (`/v1/solicitudes…` solo `VECINO`; `/v1/rutas…` solo `CONDUCTOR`), **403**.
- Los microservicios identifican al usuario por `X-Usuario-Id` y `X-Rol`, y la integración de API Gateway las **sobrescribe** con los datos del token validado: lo que envíe el cliente se descarta. Por eso el ALB y los puertos del Swarm no son accesibles desde internet.
- Cada servicio comprueba además la propiedad del recurso: un vecino que pide la solicitud de otro recibe 404.
- No hay ruta `$default`: nada se publica por omisión. Una ruta protegida nueva se agrega en `aws/api.yml` **y** en `AuthorizerHandler`.

**Throttling** ([detalle](README.md#throttling))

| Alcance | Peticiones por segundo | Ráfaga |
|---|---|---|
| Todas las rutas | 50 | 100 |
| `POST /v1/auth/login` | 5 | 10 |

Al superarlo, **429**. Es un límite aproximado.

**Concurrencia reservada y pool de conexiones** ([detalle](README.md#conexiones-a-rds-y-límite-de-la-lambda))

- La Lambda `api` de autenticación tiene `reservedConcurrency: 5` y 1 conexión por entorno: como mucho 5 conexiones, y las peticiones que exceden responden **503**. Sin este tope, 30 logins simultáneos dejaron RDS en 59 de 61 conexiones.
- Cada réplica del Swarm usa un pool de `DB_POOL_SIZE=5` (7 réplicas: 35 conexiones).
- `db.t3.micro` admite 61 conexiones en total.

**Imágenes.** ECR escanea cada imagen al subirla y los Dockerfiles ejecutan `apk upgrade`. Las 4 imágenes desplegadas el 1 de diciembre salieron del escaneo sin hallazgos ([detalle](README.md#escaneo-de-ecr)).

---

## 8. Costos, apagado y reinicio del lab

### Costos

Estimación con precios bajo demanda de `us-east-1` (la API de precios está bloqueada en el lab):

| Recurso | US$ por hora |
|---|---|
| 3 × EC2 `t3.medium` | 0,125 |
| ALB (sin tráfico) | 0,023 |
| RDS `db.t3.micro` | 0,017 |
| 3 IPv4 públicas | 0,015 |
| Discos (60 GB EC2 y 20 GB RDS) | 0,010 |
| SQS, ECR, SSM, Lambda, API Gateway y VPC Link (uso de este proyecto) | ~0 |
| **Total** | **≈ 0,19** (≈ 4,6 al día) |

El presupuesto del lab es limitado. Las `t3` funcionan en modo `unlimited`: un uso alto y sostenido de CPU agrega un cargo. [Detalle](README.md#costos-y-apagado).

### Pausar sin borrar

```bash
source aws/salidas.env
aws ec2 stop-instances --instance-ids "$MANAGER_INSTANCE_ID" "$WORKER1_INSTANCE_ID" "$WORKER2_INSTANCE_ID"
aws rds stop-db-instance --db-instance-identifier rutalimpia-db
```

Reanudar: `aws ec2 start-instances …` y `aws rds start-db-instance --db-instance-identifier rutalimpia-db`. En pausa siguen cobrando los discos y el ALB (≈ 0,03 por hora), y RDS se vuelve a encender solo a los 7 días. Para dejar el costo en cero, [elimina todo](#eliminación-de-todo).

### Si el lab detiene las instancias o se reinicia

| Qué | Qué pasa |
|---|---|
| Credenciales | **Cambian en cada sesión.** Hay que copiarlas y ejecutar `bash aws/actualizar-credenciales-github.sh`; sin eso los pipelines fallan |
| EC2 (nodos del Swarm) | Al volver a encenderse conservan sus IP **privadas**; las públicas cambian, y no importa (no hay SSH y el ALB apunta a las instancias) |
| Swarm | Se recupera al encender los nodos. En la prueba del 30 de noviembre (detener y volver a iniciar `rl-worker-2`), los otros nodos reemplazaron las tareas en menos de 1 minuto y el nodo volvió `Ready` en 20 s, pero **sin tareas**: Swarm no rebalancea solo |
| RDS | Los datos se conservan. Si está detenida, hay que iniciarla y esperar a `available` |
| SSM, ECR, SQS, Lambdas, API Gateway | No dependen de las instancias: se conservan |
| URL del API | No cambia (solo cambia si se vuelve a crear el stack) |

**Qué repetir tras un reinicio, en este orden:**

```bash
aws sts get-caller-identity                              # 1. credenciales vigentes en ~/.aws/credentials
bash aws/actualizar-credenciales-github.sh               # 2. credenciales de los pipelines
source aws/salidas.env
aws ec2 describe-instances --instance-ids "$MANAGER_INSTANCE_ID" "$WORKER1_INSTANCE_ID" "$WORKER2_INSTANCE_ID" \
  --query 'Reservations[].Instances[].[InstanceId,State.Name]' --output text      # 3. nodos en running (si no: start-instances)
aws rds describe-db-instances --db-instance-identifier rutalimpia-db \
  --query 'DBInstances[0].DBInstanceStatus' --output text                          # 4. RDS en available (si no: start-db-instance)
bash aws/swarm-estado.sh                                 # 5. servicios en 2/2 (1/1) y target groups healthy
bash aws/swarm-rebalancear.sh                            # 6. solo si hay réplicas de un servicio en el mismo nodo
```

Si `swarm-estado.sh` no encuentra la instancia, `aws/salidas.env` quedó desactualizado: `bash aws/salidas.sh` lo regenera. No hace falta volver a ejecutar `swarm-iniciar.sh` mientras los nodos conserven sus IP privadas.

---

## 9. Reconstrucción en otra cuenta y eliminación de todo

### Reconstrucción en otra cuenta

Si la cuenta del lab se desactiva, todo se vuelve a crear con los scripts y las plantillas de este repositorio, sin pasos manuales en la consola. Se hizo así el 1 de diciembre de 2026 (≈ 29 min). El procedimiento es el [paso a paso de la sección 3](#3-paso-a-paso-manual-desde-cero), con estas diferencias al empezar:

1. Con las credenciales de la cuenta nueva, comprueba que `aws sts get-caller-identity` muestra **otra** cuenta y que la región es `us-east-1`.
2. **Aparta `aws/salidas.env`**, que tiene las salidas de la cuenta anterior y los scripts lo leerían: `mv aws/salidas.env aws/salidas.env.cuenta-anterior` (está en `.gitignore`). Conserva `aws/.secretos.env`: la contraseña de RDS y la clave JWT se reutilizan.
3. Borra las carpetas `.serverless/` locales: tienen datos de la cuenta anterior.
4. Tras el paso 9, ejecuta `bash aws/actualizar-credenciales-github.sh` para que los pipelines apunten a la cuenta nueva.

**Qué se pierde:** los datos de RDS (usuarios, solicitudes, camiones, hojas y paradas), que se vuelven a crear con los [datos de prueba](#datos-de-prueba). La URL del API cambia: la vigente queda en `API_URL`. Detalle en el [README](README.md#reconstrucción-en-otra-cuenta).

### Eliminación de todo

El orden importa: **primero el API y las Lambdas, después la infraestructura**. El stack `rutalimpia-api` usa las funciones de `ms-autenticacion-dev`, y las Lambdas usan la red de `rutalimpia-infra`; CloudFormation no deja borrar un stack mientras otro depende de él.

```bash
# 1. API Gateway
aws cloudformation delete-stack --stack-name rutalimpia-api
aws cloudformation wait stack-delete-complete --stack-name rutalimpia-api

# 2. Lambdas
(cd ../ms-asignacion   && npx --yes serverless@3.38.0 remove --stage dev)
(cd ../ms-autenticacion && npx --yes serverless@3.38.0 remove --stage dev)

# 3. Infraestructura (pide escribir "rutalimpia-infra" para confirmar)
bash aws/eliminar-infra.sh
```

`eliminar-infra.sh` borra el stack `rutalimpia-infra`: las 3 EC2 (y con ellas el Swarm), RDS **con todos sus datos y sin snapshot final**, SQS y su DLQ, los repositorios ECR con sus imágenes, el ALB y los grupos de seguridad. Elimina también los parámetros de SSM (AMI, secretos, token y `/rutalimpia/tag/*`) y `aws/salidas.env`. Conserva `aws/.secretos.env`.

Para comprobar que no queda nada:

```bash
aws cloudformation list-stacks --stack-status-filter CREATE_COMPLETE UPDATE_COMPLETE \
  --query 'StackSummaries[].StackName' --output text      # no deben aparecer rutalimpia-* ni ms-*
aws ssm get-parameters-by-path --path /rutalimpia --recursive --query 'Parameters[].Name' --output text
```

Los secrets de GitHub (`AWS_*`) no se eliminan solos: bórralos si ya no se usan (`gh secret delete AWS_ACCESS_KEY_ID --org RutaLimpia`, y lo mismo con las otras dos).

---

## 10. Problemas conocidos

Lo que realmente nos pasó, con su causa y su solución.

| # | Síntoma | Causa | Solución |
|---|---|---|---|
| 1 | Un pipeline falla con `ExpiredToken` o `InvalidClientTokenId` aunque ya actualizaste las credenciales | El repositorio tiene **secrets propios** (`AWS_ACCESS_KEY_ID`, etc.) que **tapan los de la organización**. Le pasó a `ms-autenticacion`, que conservaba secrets antiguos | `gh secret list -R RutaLimpia/<repo>`. Borra los tres: `gh secret delete AWS_ACCESS_KEY_ID -R RutaLimpia/<repo>` (y `AWS_SECRET_ACCESS_KEY`, `AWS_SESSION_TOKEN`). Re-ejecuta: `gh run rerun <id> -R RutaLimpia/<repo> --failed` |
| 2 | En Git Bash, `aws logs tail /aws/lambda/...` falla con una ruta como `C:/Program Files/Git/aws/lambda/...`; lo mismo con `/rutalimpia/...` | Git Bash convierte los argumentos que empiezan con `/` en rutas de Windows | Antepón `MSYS_NO_PATHCONV=1` al comando. Los scripts de `aws/` ya lo definen |
| 3 | Al ejecutar `bash aws/...` en cmd o PowerShell, no encuentra `aws`, `docker` o las credenciales | En Windows, `bash` fuera de Git Bash abre **WSL**, otro entorno | Abre **Git Bash** y ejecuta ahí todos los scripts |
| 4 | `ExpiredToken`, `The security token included in the request is expired` o `Credenciales inválidas o vencidas` | Las credenciales del lab duran una sesión | Copia las nuevas desde **AWS Details → AWS CLI** a `~/.aws/credentials`, comprueba con `aws sts get-caller-identity` y ejecuta `bash aws/actualizar-credenciales-github.sh` |
| 5 | `Too many connections` en RDS, o los servicios no logran abrir sesión en la base | `db.t3.micro` admite 61 conexiones. Con el pool de 10 por réplica y sin tope en la Lambda se agotaban | `DB_POOL_SIZE=5` en el Swarm, `reservedConcurrency: 5` y 1 conexión en la Lambda. Antes de escalar, suma réplicas × 5 + 5. [Detalle](README.md#conexiones-a-rds-y-límite-de-la-lambda) |
| 6 | `curl http://localhost:8082/...` en un nodo se queda sin respuesta | El routing mesh de Swarm no atiende IPv6 (`::1`) | Usa `http://127.0.0.1:8082/...` |
| 7 | Las tareas de un servicio tardan mucho en arrancar, se reinician en bucle o quedan `unhealthy` en una instancia con poca CPU | Arrancar Spring consume mucha CPU. Con 0,5 CPU se midieron cerca de 108 s, más de lo que tolera el healthcheck | El stack usa 1 CPU por tarea y `start_period: 120s` (una instancia tarda unos 47 s; 65 a 75 s si arrancan las 6 a la vez). Espera y revisa con `bash aws/swarm-comando.sh "docker service ps --no-trunc rutalimpia_<servicio>"` |
| 8 | **La cuenta del lab se desactivó** unos 30 minutos después de una prueba de carga de 150 logins | Una prueba de carga contra el API en una cuenta de laboratorio | **No hagas pruebas de carga ni ráfagas.** Usa pocas peticiones seguidas (sección 6). Si ocurre, [reconstruye en otra cuenta](#reconstrucción-en-otra-cuenta) (≈ 29 min) |
| 9 | RDS genera cargos de *Extended Support* | MySQL 8.0 salió del soporte estándar de RDS el 31 de julio de 2026 y crear una instancia 8.0 los activa | La plantilla usa **MySQL 8.4** (también la versión del entorno local) |
| 10 | `Docker no está disponible` al ejecutar `subir-imagenes.sh`, o `Docker Desktop is unable to start` | Docker Desktop está detenido o su motor no inició | Abre Docker Desktop, espera a que diga *Engine running* y repite: `docker version` debe responder |
| 11 | `swarm-desplegar.sh` o `swarm-actualizar-servicio.sh` espera sin avanzar | Otro despliegue tiene el lock (`/var/lock/rutalimpia-deploy` en el manager) | Espera: toman turno hasta `ESPERA_LOCK` (900 s). Si no hay otro despliegue en curso, revisa la ejecución anterior en Actions |
| 12 | `swarm-desplegar.sh` falla porque la imagen del tag guardado no está en ECR | Quedó un parámetro `/rutalimpia/tag/<servicio>` de un entorno que se eliminó | `eliminar-infra.sh` ya borra `/rutalimpia/tag/*`. Si ocurre, bórralos con `aws ssm delete-parameter --name /rutalimpia/tag/<servicio>`, o fuerza una versión con `TAG=1.1 bash aws/swarm-desplegar.sh` |
| 13 | `aws/salidas.env` apunta a recursos que no existen | Quedó de otra cuenta o de un stack eliminado | `bash aws/salidas.sh` lo regenera (o, para otra cuenta, aparta el archivo antes: sección 9) |

---

## 11. Decisiones técnicas

Resumen. Cada decisión, con su justificación y sus límites, está en el [README](README.md).

| Decisión | En una línea | Detalle |
|---|---|---|
| **Docker Swarm en EC2, no ECS** | El mismo `docker-compose.yml` funciona en local y en AWS, y el clúster se crea y se opera con scripts. El clúster queda sin estado (RDS guarda los datos) | [Docker Swarm](README.md#docker-swarm), [Uso en AWS](README.md#uso-en-aws) |
| **3 nodos, 1 manager y 2 workers, en 2 zonas** | Muestra los dos roles y es lo más simple de operar. Concesión: el plano de control no tiene redundancia (producción: 3 managers en 3 zonas) | [Un manager y dos workers](README.md#un-manager-y-dos-workers) |
| **Réplicas por servicio** (2, 2, 2 y 1) | Más réplicas donde la caída se nota (solicitudes, rutas, y flota por la Lambda de asignación); autenticacion, con 1, porque el login lo atiende la Lambda | [Réplicas](README.md#réplicas) |
| **Actualización `start-first` con rollback automático** | Sin caída al desplegar y vuelta atrás si la tarea nueva falla | [Actualización y reversión](README.md#actualización-y-reversión-update_config-rollback_config) |
| **VPC por defecto sin NAT** | El NAT cobra por hora y por tráfico. Los nodos tienen IP pública para salir, y su grupo de seguridad no admite conexiones entrantes de internet | [Red: VPC por defecto sin NAT, SSM sin SSH](README.md#red-vpc-por-defecto-sin-nat-ssm-sin-ssh) |
| **SSM en vez de SSH** | Puerto 22 cerrado, acceso controlado por IAM, sin llaves que repartir y cada comando queda registrado | [Acceso a los nodos](README.md#acceso-a-los-nodos) |
| **MySQL 8.4** | El soporte estándar de 8.0 en RDS terminó el 31-07-2026 y activa el cobro de Extended Support | [Qué crea la plantilla](README.md#qué-crea-la-plantilla) |
| **API Gateway como única entrada, con authorizer por ruta** | JWT y rol por ruta; las cabeceras de identidad se sobrescriben; las rutas internas no se publican | [API Gateway](README.md#api-gateway) |
| **Concurrencia reservada 5 y pool de conexiones** | Protege a RDS de una ráfaga contra el login | [Conexiones a RDS](README.md#conexiones-a-rds-y-límite-de-la-lambda) |
| **Espera de solicitudes sin camión** (`maxReceiveCount` 60 y DLQ) | La solicitud sigue pendiente cerca de 1 hora y se asigna sola al liberarse un camión | [Espera de solicitudes](README.md#espera-de-solicitudes-sin-camión-maxreceivecount) |
| **Secretos en SSM y Docker secrets** | Ninguno viaja en un comando ni se imprime | [Manejo de secretos](README.md#manejo-de-secretos) |
| **Versión de cada servicio en SSM** | Redesplegar el stack nunca revierte un servicio; el SHA une commit, imagen y despliegue | [Versiones por servicio](README.md#versiones-por-servicio) |
| **Un pipeline por repositorio** | Despliegan de a uno, con el mismo SHA como tag y trazabilidad hasta el Swarm. El de infraestructura valida, aprovisiona y comprueba | [CI/CD](README.md#cicd) |
| **Escaneo de ECR que avisa y no bloquea** | En el lab no hay otra forma de corregir una imagen base ajena al cambio. En producción conviene bloquear los CRITICAL | [Escaneo de ECR](README.md#escaneo-de-ecr) |
