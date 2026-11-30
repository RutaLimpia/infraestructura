# Guía de despliegue en AWS - RutaLimpia

**Para quién:** el integrante del equipo que sube el proyecto a AWS. No necesitas conocer el código en detalle; sí necesitas acceso a la cuenta AWS Academy y a este repositorio de GitHub.

**Región:** `us-east-1` (todo el proyecto está configurado para esta región).

---

## 0. Antes de empezar

### 0.1 Estado del código

Esta guía asume que el código ya tiene los cambios de seguridad y consistencia. **Pero el código todavía no está listo para desplegar en estos cuatro puntos.** Hay que resolverlos antes del paso 5 o no funcionará:

| Pendiente | Dónde | Por qué bloquea |
|---|---|---|
| Configuración VPC en la Lambda de autenticación | `ms-autenticacion/serverless.yml` | Sin VPC, la Lambda no llega a RDS privado |
| Configuración VPC en la Lambda de asignación | `ms-asignacion/serverless.yml` | Sin VPC, no llega al ALB interno ni a SQS por red privada |
| Dockerfile de solicitudes, flota y rutas | Cada carpeta `ms-*` | ECS necesita una imagen para cada servicio |
| Endpoint de salud (`/actuator/health`) | Los tres servicios ECS | El ALB necesita un health check |
| Versionamiento de la API | Ya implementado | Todas las rutas llevan el prefijo `/v1` |

Pregunta al responsable del código si ya están resueltos antes de seguir.

### 0.2 Herramientas en tu computadora

- AWS CLI v2 (`aws --version`)
- Docker Desktop (para construir las imágenes)
- JDK 21 y Maven (`java -version`, `mvn -v`)
- Node.js 18 o superior (para `npx serverless`)
- Git

### 0.3 Acceso a AWS Academy

1. Entra al lab de AWS Academy y abre **AWS Details** → **AWS CLI**.
2. Copia `aws_access_key_id`, `aws_secret_access_key` y `aws_session_token`.
3. Guárdalos en `~/.aws/credentials` con el perfil `default`, o expórtalos en tu terminal.
4. Verifica:
   ```
   aws sts get-caller-identity
   ```
   Debe mostrar tu cuenta y el rol `LabRole`.

**Importante:** las credenciales del lab caducan (normalmente en unas horas). Si un comando falla con `ExpiredToken`, vuelve a copiarlas.

**Nunca** subas credenciales al repositorio.

### 0.4 Qué servicios debe permitir el lab

Confirma que puedes usar: VPC, RDS, SQS, ECR, ECS, Application Load Balancer, API Gateway, Lambda, CloudWatch Logs y Secrets Manager (o solo GitHub Secrets). Si alguno no aparece, avisa al responsable antes de avanzar.

---

## 1. Arquitectura en una página

```
Internet
   │
   ▼
API Gateway (HTTP API) ──► Lambda authorizer  (valida JWT)
   │
   ├── /v1/auth/*        ──► Lambda autenticación (pública, sin token)
   ├── /v1/solicitudes/* ──► VPC Link ──► ALB interno ──► ECS solicitudes (8082)
   └── /v1/rutas/*       ──► VPC Link ──► ALB interno ──► ECS rutas (8084)

Cola SQS (asignación) ──► Lambda asignación ──► ALB interno ──► ECS flota (8083)
                                              └──────────────► ECS rutas, ECS solicitudes
RDS MySQL: db_autenticacion, db_solicitudes, db_flota, db_rutas
Cola SQS: DLQ para mensajes que fallan varias veces
```

**Rutas que NO van a API Gateway** (son internas, solo las llama la Lambda de asignación):
- `/v1/flota/*` (todas)
- `POST /v1/rutas/hojas`
- `POST /v1/rutas/paradas`
- `PUT /v1/solicitudes/{id}/estado`
- `GET /v1/solicitudes/{id}/estado`

---

## 2. Red (VPC)

Crea o usa una VPC con **dos subredes privadas en zonas distintas** (por ejemplo `us-east-1a` y `us-east-1b`). Las subredes privadas no tienen IP pública.

Crea estos grupos de seguridad (Security Groups):

| Nombre | Entrada permitida | Para qué |
|---|---|---|
| `sg-alb` | HTTP 80 desde `sg-vpclink` y `sg-lambda` | ALB interno |
| `sg-ecs` | Puertos 8082, 8083, 8084 desde `sg-alb` | Contenedores |
| `sg-rds` | MySQL 3306 desde `sg-ecs` y `sg-lambda` | Base de datos |
| `sg-lambda` | (ninguna entrada; la Lambda solo sale) | Lambdas dentro de la VPC |
| `sg-vpclink` | (ninguna entrada) | VPC Link de API Gateway |

Salida de Lambda hacia SQS: hace falta **NAT gateway** o **endpoint VPC de SQS**. Ver la decisión en la sección 10.

---

## 3. Base de datos (RDS MySQL)

1. Crea una instancia **RDS MySQL 8.0** (clase `db.t3.micro` o `db.t4g.micro` para pruebas).
2. Ubícala en las subredes privadas, con el grupo `sg-rds`. **No** la hagas pública.
3. Usuario maestro y contraseña: guárdalos en un lugar seguro. Serán `RDS_USER` y `RDS_PASSWORD`.
4. Crea las cuatro bases de datos:
   ```sql
   CREATE DATABASE db_autenticacion;
   CREATE DATABASE db_solicitudes;
   CREATE DATABASE db_flota;
   CREATE DATABASE db_rutas;
   ```
5. Anota el endpoint de la instancia. La URL JDBC sería:
   `jdbc:mysql://<endpoint>:3306/db_autenticacion`
   (la Lambda de autenticación usa esta; los servicios ECS usan una URL por base).

**Esquema de tablas:** los servicios crean las tablas al arrancar (`ddl-auto=update`). Esto es aceptable para la entrega, pero no para producción. Ver sección 10.

---

## 4. Colas SQS

1. Crea la **DLQ** primero: `rutalimpia-asignacion-dlq` (tipo Standard).
2. Crea la cola principal `rutalimpia-asignacion`:
   - **Visibility timeout:** 60 segundos (debe ser mayor que el timeout de la Lambda, que es 29 s).
   - **Redrive policy:** DLQ `rutalimpia-asignacion-dlq`, **maxReceiveCount = 5**.
3. Anota la URL de la cola (`SQS_QUEUE_URL`) y su ARN (`SQS_ARN`).

---

## 5. Imágenes Docker (ECR) para los servicios ECS

Para cada servicio (`solicitudes`, `flota`, `rutas`):

1. Crea un repositorio ECR: `rutalimpia/solicitudes`, `rutalimpia/flota`, `rutalimpia/rutas`.
2. Inicia sesión y construye:
   ```
   aws ecr get-login-password --region us-east-1 | docker login --username AWS --password-stdin <cuenta>.dkr.ecr.us-east-1.amazonaws.com
   cd ms-solicitudes
   mvn -q package -DskipTests
   docker build -t rutalimpia/solicitudes .
   docker tag rutalimpia/solicitudes <cuenta>.dkr.ecr.us-east-1.amazonaws.com/rutalimpia/solicitudes:latest
   docker push <cuenta>.dkr.ecr.us-east-1.amazonaws.com/rutalimpia/solicitudes:latest
   ```
3. Repite para `ms-flota` y `ms-rutas`.

Si el repositorio no tiene `Dockerfile`, ese es el pendiente de la sección 0.1.

---

## 6. ALB interno

1. Crea un **Application Load Balancer interno** en la VPC, con `sg-alb` y las dos subredes privadas.
2. Crea tres **target groups** de tipo IP (para Fargate):
   - `tg-solicitudes` → puerto 8082
   - `tg-flota` → puerto 8083
   - `tg-rutas` → puerto 8084
   - Health check: `/actuator/health` (requiere el endpoint de salud del pendiente 0.1).
3. Crea un listener HTTP 80 con reglas por ruta:
   - `/v1/solicitudes*` → `tg-solicitudes`
   - `/v1/flota*` → `tg-flota`
   - `/v1/rutas*` → `tg-rutas`
4. Anota el DNS del ALB, por ejemplo `http://<dns-alb>`. Esa **base sin ruta** es el valor de `FLOTA_URL`, `RUTAS_URL` y `SOLICITUDES_URL`. El código agrega la ruta (`/v1/flota/...`, `/v1/rutas/...`, `/v1/solicitudes/...`) en cada llamada, así que no la pongas en la variable.

---

## 7. ECS (Fargate) para solicitudes, flota y rutas

1. Crea un **cluster** ECS (tipo Fargate).
2. Para cada servicio, crea una **task definition**:
   - Imagen: la de ECR del paso 5.
   - CPU 256, memoria 512 MB (suficiente para pruebas).
   - Puerto del contenedor: 8082, 8083 u 8084.
   - Variables de entorno:
     - Todos: `SPRING_DATASOURCE_URL` (URL de su base), `SPRING_DATASOURCE_USERNAME`, `SPRING_DATASOURCE_PASSWORD`, `SPRING_DATASOURCE_DRIVER_CLASS_NAME=com.mysql.cj.jdbc.Driver`.
     - Solicitudes: `SQS_QUEUE_URL` (la URL del paso 4), `SOLICITUDES_URL` no aplica aquí.
     - Rutas: `SOLICITUDES_URL` = base del ALB interno (`http://<dns-alb>`, sin ruta).
   - Las contraseñas van en **Secrets Manager** o en variables de entorno del servicio, nunca en la imagen.
3. Crea un **servicio** por cada task definition:
   - Lanzamiento: Fargate.
   - Subredes privadas, grupo `sg-ecs`, sin IP pública.
   - Asocia el target group correspondiente.
   - Número de tareas: 1.

**Solicitudes necesita permiso para enviar a SQS.** En el rol de la tarea, agrega `sqs:SendMessage` sobre la cola del paso 4. (AWS Academy usa `LabRole`; confirma que tenga ese permiso.)

---

## 8. Lambda de autenticación y authorizer

Desde `ms-autenticacion/`:

1. Revisa que `serverless.yml` tenga la configuración VPC (pendiente 0.1): subredes privadas y `sg-lambda`.
2. Confirma las variables de entorno en el entorno de deploy:
   - `JWT_SECRET` (mínimo 32 bytes; genéralo con un generador de contraseñas)
   - `RDS_URL` (por ejemplo `jdbc:mysql://<endpoint>:3306/db_autenticacion`)
   - `RDS_USER`, `RDS_PASSWORD`
3. Construye y despliega:
   ```
   cd ms-autenticacion/autenticacion
   mvn -q package -DskipTests
   cd ..
   npx serverless@3.38.0 deploy --stage dev
   ```
4. El despliegue crea dos funciones: `api` (Spring Boot) y `authorizer` (valida JWT).
5. Anota el ARN de la función `authorizer` y la URL de la función `api`.

---

## 9. Lambda de asignación

Desde `ms-asignacion/`:

1. Revisa que `serverless.yml` tenga VPC (pendiente 0.1) y el trigger SQS (ya está).
2. Variables de entorno:
   - `FLOTA_URL` = base del ALB interno (`http://<dns-alb>`, sin ruta)
   - `RUTAS_URL` = la misma base del ALB
   - `SOLICITUDES_URL` = la misma base del ALB
   - `SQS_ARN` = ARN de la cola del paso 4
3. Construye y despliega:
   ```
   cd ms-asignacion
   mvn -q package -DskipTests
   npx serverless@3.38.0 deploy --stage dev
   ```
   (El jar con dependencias se genera con el plugin shade.)
4. Verifica en la consola de Lambda que el trigger SQS aparece y que el **batch size es 1**.

---

## 10. API Gateway (HTTP API)

1. Crea un **HTTP API**.
2. Crea un **VPC Link** con `sg-vpclink` y las subredes privadas. Asócialo al ALB interno.
3. **Authorizer:** tipo Lambda, formato de respuesta "simple responses" (payload 2.0), origen de identidad `$request.header.Authorization`. Apunta a la función `authorizer` del paso 8. Resultado en caché: 0 segundos mientras pruebas.
4. **Integraciones y rutas:**

   | Ruta | Integración | Authorizer | Notas |
   |---|---|---|---|
   | `POST /v1/auth/registro` | Lambda `api` | No | Público |
   | `POST /v1/auth/login` | Lambda `api` | No | Público; agrega throttling (ver abajo) |
   | `POST /v1/solicitudes` | VPC Link → ALB | Sí | |
   | `GET /v1/solicitudes` | VPC Link → ALB | Sí | |
   | `GET /v1/solicitudes/{id}` | VPC Link → ALB | Sí | |
   | `GET /v1/rutas/conductor/{conductorId}/hojas` | VPC Link → ALB | Sí | |
   | `GET /v1/rutas/hojas/{hojaRutaId}/paradas` | VPC Link → ALB | Sí | |
   | `PUT /v1/rutas/paradas/{id}/resultado` | VPC Link → ALB | Sí | |

5. **Mapeo de headers** (en cada integración de ruta protegida): 
   - `X-Usuario-Id` ← `$context.authorizer.usuarioId`
   - `X-Rol` ← `$context.authorizer.rol`

   Sin este mapeo, los servicios responden 400 (falta el header). Es el paso más fácil de olvidar.

6. **No crees rutas públicas para los endpoints internos** (lista de la sección 1).
7. **Throttling** en `POST /v1/auth/login`: límite de peticiones por segundo y por ráfaga (por ejemplo 5 y 10). Así se limita la adivinación de contraseñas.
8. Despliega el API en una etapa `dev` y anota la URL pública.

---

## 11. Esquema de la base de datos

Los servicios usan `ddl-auto=update`: crean o alteran las tablas al arrancar.

- **Para la entrega:** déjalo así. Arranca cada servicio una vez y revisa que las tablas aparezcan en RDS.
- **Antes de producción:** cambia a `validate` y crea las tablas con un script SQL revisado.

---

## 12. Secretos y workflow de GitHub

En el repositorio, **Settings → Secrets and variables → Actions**, crea:

| Secreto | Valor |
|---|---|
| `AWS_ACCESS_KEY_ID` | Del lab (cambia en cada sesión) |
| `AWS_SECRET_ACCESS_KEY` | Del lab |
| `AWS_SESSION_TOKEN` | Del lab |
| `JWT_SECRET` | Mínimo 32 bytes |
| `RDS_URL` | JDBC de `db_autenticacion` |
| `RDS_USER` | Usuario de RDS |
| `RDS_PASSWORD` | Contraseña de RDS |

Para `ms-asignacion` (cuando tenga workflow propio) también: `FLOTA_URL`, `RUTAS_URL`, `SOLICITUDES_URL`, `SQS_ARN`.

**Estado actual:** solo `ms-autenticacion` tiene workflow (`.github/workflows/deploy.yml`). Se dispara con `push` a `main`. Los demás servicios se despliegan a mano (pasos 7 y 9) hasta que tengan su propio workflow.

---

## 13. Pruebas de humo

Reemplaza `<API>` por la URL pública del HTTP API.

1. **Registro** (debe responder 201 y el rol `VECINO`):
   ```
   curl -X POST <API>/v1/auth/registro -H "Content-Type: application/json" -d "{\"nombre\":\"Ana\",\"email\":\"ana@prueba.cl\",\"password\":\"clave123\"}"
   ```
2. **Login** (debe devolver `token`):
   ```
   curl -X POST <API>/v1/auth/login -H "Content-Type: application/json" -d "{\"email\":\"ana@prueba.cl\",\"password\":\"clave123\"}"
   ```
3. **Solicitud sin token** (debe responder 401):
   ```
   curl -X POST <API>/v1/solicitudes -H "Content-Type: application/json" -d "{\"direccion\":\"Calle 1\",\"tipoResiduo\":\"VIDRIO\",\"horarioPreferido\":\"AM\"}"
   ```
4. **Solicitud con token** (debe responder 202 con folio):
   ```
   curl -X POST <API>/v1/solicitudes -H "Content-Type: application/json" -H "Authorization: Bearer <token>" -d "{\"direccion\":\"Calle 1\",\"tipoResiduo\":\"VIDRIO\",\"horarioPreferido\":\"AM\"}"
   ```
5. **Endpoint interno desde internet** (debe responder 404, porque no existe la ruta pública):
   ```
   curl -X GET <API>/v1/flota/camiones
   ```
6. **Revisa la cola:** el mensaje debe aparecer en SQS y la Lambda debe procesarlo (CloudWatch Logs de `ms-asignacion`).

Si el paso 4 responde 400 con "falta X-Usuario-Id", revisa el mapeo de headers (paso 10.5).

---

## 14. Costos y apagado

Recursos que cobran por hora aunque no se usen: **RDS, ALB, NAT gateway, ECS (tareas Fargate)**. Para apagar al terminar:

- ECS: pon el número de tareas de cada servicio en 0.
- RDS: detén la instancia (se reinicia sola a los 7 días; anótalo).
- NAT gateway: elimínalo si no lo necesitas.
- ALB: elimínalo.

---

## 15. Checklist final

- [ ] `aws sts get-caller-identity` funciona
- [ ] VPC, subredes privadas y grupos de seguridad creados
- [ ] RDS con las cuatro bases
- [ ] SQS con DLQ y redrive policy
- [ ] Imágenes en ECR (tres servicios)
- [ ] ALB interno con tres target groups y health checks en verde
- [ ] ECS con tres servicios corriendo
- [ ] Lambda `api` y `authorizer` desplegadas
- [ ] Lambda `asignacion` desplegada con trigger SQS, batch size 1
- [ ] HTTP API con authorizer, VPC Link y mapeo de headers
- [ ] Endpoints internos sin ruta pública
- [ ] Throttling en login
- [ ] Pruebas de humo 1 a 6 pasan
- [ ] Secretos de GitHub cargados
- [ ] Anotadas todas las URLs y ARNs en un lugar seguro

---

## Pendientes de código (para el responsable del código, antes del paso 5)

1. Configuración VPC en `ms-autenticacion/serverless.yml` y `ms-asignacion/serverless.yml`.
2. Dockerfile en `ms-solicitudes`, `ms-flota` y `ms-rutas`.
3. Endpoint de salud (`spring-boot-starter-actuator`) en los tres servicios ECS.
4. Versionamiento: ya implementado con el prefijo `/v1` en todas las rutas.
5. Workflows de deploy para los demás servicios.

---

## 16. Decisiones pendientes

- **Consola o infraestructura como código.** Si lo hacen a mano, sigue esta guía en orden y anota cada ID. Si lo hacen con CloudFormation, la guía sirve como especificación.
- **NAT gateway o endpoint VPC de SQS.** El NAT es más simple y más caro. El endpoint VPC es más barato.
- **Versionamiento de la API.** Ya está implementado con `/v1`. No hay que decidir nada.
