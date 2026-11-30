# Guía 1.3.2 - Alcances, responsabilidades y funciones de microservicios

**Caso:** 02 - RutaLimpia
**Asignatura:** Java: Diseño y Construcción de Soluciones Nativas en Nube (JVY0101)

## Resumen

RutaLimpia tiene cuatro microservicios de negocio y tres componentes de apoyo. El vecino registra una solicitud y recibe un folio de inmediato; la asignación del camión se procesa de forma asíncrona. Todo acceso externo entra por Amazon API Gateway, que valida el JWT mediante un Lambda authorizer.

| Tipo | Componente | Rol |
|---|---|---|
| Microservicio | Autenticación y usuarios | Identidad y tokens |
| Microservicio | Solicitudes de retiro | Recepción de solicitudes y estado |
| Microservicio | Flota | Disponibilidad de camiones |
| Microservicio | Rutas | Hojas de ruta y resultado de paradas |
| Apoyo | Amazon API Gateway | Punto único de entrada y autorización |
| Apoyo | Amazon SQS | Cola de solicitudes de asignación (con DLQ) |
| Apoyo | AWS Lambda de asignación | Procesa la cola y coordina Flota, Rutas y Solicitudes |

---

## Ficha de Microservicio 1

**Nombre del microservicio:** Autenticación y usuarios

**Propósito general:** Administrar la identidad de los usuarios de RutaLimpia (vecinos y conductores) y emitir los tokens JWT que API Gateway usa para autorizar cada petición.

**Funciones clave:**
- Registrar usuarios. El registro público siempre crea rol `VECINO`; el cliente no puede elegir el rol.
- Autenticar credenciales (contraseña con BCrypt) y emitir un JWT con `uid`, `rol` y `nombre`.
- Validar tokens mediante el Lambda authorizer, que entrega `usuarioId` y `rol` a API Gateway.

**Interacciones con otros microservicios:**
- Amazon API Gateway: el authorizer valida el token antes de enrutar cualquier petición protegida.
- Los demás microservicios no consultan a este servicio: confían en la identidad que llega validada desde el gateway.
- Base de datos propia (RDS MySQL, `DB-Autenticacion`).

**Justificación del aislamiento:**
- **Seguridad:** concentra credenciales y la clave de firma en un solo dominio. Ningún otro servicio maneja contraseñas.
- **Mantenibilidad:** cambiar el mecanismo de autenticación (por ejemplo, migrar a Amazon Cognito) no obliga a modificar los servicios de negocio.
- **Escalabilidad:** su carga es transversal y tiene un patrón distinto al de los servicios operativos.

---

## Ficha de Microservicio 2

**Nombre del microservicio:** Solicitudes de retiro

**Propósito general:** Administrar el ciclo de vida de una solicitud de retiro, desde su recepción inmediata con folio hasta su estado final, sin depender de la disponibilidad de la flota.

**Funciones clave:**
- Crear la solicitud (dirección, tipo de residuo, horario preferido) y devolver un folio `RL-XXXXXXXX` con código **202 Accepted**. El `vecinoId` sale del header `X-Usuario-Id`, nunca del body.
- Permitir que el vecino consulte sus solicitudes, y solo las suyas. Una solicitud ajena responde 404.
- Publicar en Amazon SQS el mensaje de asignación (solicitud, folio, dirección, tipo de residuo) y mantener el estado: `PENDIENTE`, `ASIGNADA`, `REALIZADA`, `NO_REALIZADA`.

**Interacciones con otros componentes:**
- Amazon API Gateway: recibe las peticiones del vecino ya autorizadas; el identificador del usuario llega en `X-Usuario-Id`.
- Amazon SQS: publica el mensaje de asignación. No invoca a Flota ni a Rutas de forma directa.
- Lambda de asignación: actualiza el estado a `ASIGNADA` mediante un endpoint interno (red privada).
- Rutas: recibe el resultado final de cada retiro (`REALIZADA` / `NO_REALIZADA`) mediante `PUT /v1/solicitudes/{id}/estado` por red privada, y actualiza el estado de la solicitud.

**Justificación del aislamiento:**
- **Disponibilidad:** es el servicio de cara al vecino. Debe seguir aceptando solicitudes aunque Flota o Rutas estén caídos; la cola desacopla ese flujo.
- **Escalabilidad:** la recepción de solicitudes tiene picos distintos a los de la asignación y la operación en terreno.
- **Mantenibilidad:** concentra el modelo y las reglas de estado de la solicitud, que es el dato central del negocio.

---

## Ficha de Microservicio 3

**Nombre del microservicio:** Flota

**Propósito general:** Gestionar el listado de camiones y su disponibilidad. Es la única fuente de verdad sobre qué vehículos pueden recibir nuevos retiros.

**Funciones clave:**
- Registrar, actualizar y consultar los camiones de la flota.
- Informar qué camiones están disponibles.
- Reservar un camión de forma **atómica** (`UPDATE ... WHERE disponible = true`). Si dos procesos intentan tomar el mismo camión, solo uno lo logra; el otro recibe 409.

**Interacciones con otros componentes:**
- Lambda de asignación: principal consumidor. Consulta disponibles y reserva; si la asignación falla después de reservar, libera el camión.
- Rutas: validación de existencia del camión al construir la hoja de ruta (pendiente de implementar en Rutas).
- No expone operaciones al vecino ni al conductor. No está asociado a rutas de API Gateway: solo es accesible desde la red privada.

**Justificación del aislamiento:**
- **Recurso limitado:** la flota es el cuello de botella del negocio. Encapsular su disponibilidad en un único servicio evita estados inconsistentes.
- **Disponibilidad del flujo principal:** aislarlo detrás de la cola impide que su caída bloquee al vecino.
- **Mantenibilidad:** las reglas de capacidad y elegibilidad evolucionan por separado de la lógica de solicitudes.

---

## Ficha de Microservicio 4

**Nombre del microservicio:** Rutas

**Propósito general:** Construir y mantener la hoja de ruta de cada camión, incorporando los retiros asignados y registrando el resultado de cada parada informado por el conductor.

**Funciones clave:**
- Incorporar un retiro asignado a la hoja de ruta del camión (llamado por la Lambda de asignación).
- Entregar al conductor el listado de sus hojas y paradas. Solo el conductor dueño de la hoja accede; otra hoja responde 404.
- Registrar si cada retiro fue `REALIZADA` o `NO_REALIZADA`. Cualquier otro valor se rechaza con 400.

**Interacciones con otros componentes:**
- Lambda de asignación: crea la hoja y la parada (red privada).
- Amazon API Gateway: recibe las consultas y registros del conductor con `X-Usuario-Id` y `X-Rol`. Solo el rol `CONDUCTOR` tiene acceso.
- Solicitudes: notifica el resultado final de cada parada con `PUT /v1/solicitudes/{id}/estado` (red privada). Si la notificación falla, el error se devuelve al conductor, que puede reintentar; reenviar el mismo estado es seguro.

**Justificación del aislamiento:**
- **Separación de contextos:** es el único servicio de cara al conductor, con un modelo de datos (paradas, orden, resultado) distinto al de la solicitud del vecino.
- **Mantenibilidad:** la lógica de armado de rutas es la que más cambia en el tiempo; aislarla evita impactar la recepción de solicitudes.
- **Escalabilidad:** su carga se concentra en las horas de operación en terreno.

---

## Componentes de apoyo (no son microservicios propios)

- **Amazon API Gateway:** entrada única. Valida el JWT con el Lambda authorizer y envía `X-Usuario-Id` y `X-Rol` a cada servicio.
- **Amazon SQS:** cola de asignación. Los mensajes que fallan tras varios intentos pasan a una DLQ.
- **AWS Lambda de asignación:** consume la cola de a un mensaje. Reserva el primer camión libre, crea hoja y parada, y marca la solicitud como `ASIGNADA`. Si no hay camión, el mensaje se reintenta.
