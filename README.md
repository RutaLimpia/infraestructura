# RutaLimpia - Infraestructura

Documentación de arquitectura y despliegue en AWS del caso RutaLimpia.

## Contenido

| Archivo | Descripción |
|---|---|
| `Guia_Despliegue_AWS_RutaLimpia.md` | Guía paso a paso para desplegar en AWS: red, RDS, SQS, ECR, ECS, ALB interno, Lambdas, API Gateway, secretos y pruebas de humo. |
| `Solucion_Caso02_RutaLimpia_v2.drawio` | Diagrama de arquitectura. Se abre en [draw.io](https://app.diagrams.net). |
| `Ficha_Guia_1_3_2_RutaLimpia.md` | Fichas de alcance, responsabilidades e interacciones de cada microservicio. |

## Repositorios del sistema

| Repositorio | Componente |
|---|---|
| [ms-autenticacion](https://github.com/RutaLimpia/ms-autenticacion) | Usuarios, JWT y Lambda authorizer |
| [ms-solicitudes](https://github.com/RutaLimpia/ms-solicitudes) | Solicitudes de retiro y publicación en SQS |
| [ms-flota](https://github.com/RutaLimpia/ms-flota) | Camiones y reserva atómica |
| [ms-rutas](https://github.com/RutaLimpia/ms-rutas) | Hojas de ruta y resultado de paradas |
| [ms-asignacion](https://github.com/RutaLimpia/ms-asignacion) | Lambda que asigna camiones desde SQS |

Todas las APIs usan el prefijo de versión `/v1`.
