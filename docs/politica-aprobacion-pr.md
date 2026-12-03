# Política de aprobación de PRs y autoridad de entrega

> **Importante:** un agente, bot o LLM no debe aprobar su propio trabajo ni saltarse las reglas de protección de rama. La seguridad y la separación de responsabilidades tienen prioridad sobre la velocidad.

## Problema

GitHub no permite que el autor de un Pull Request lo apruebe cuando la rama exige aprobación. Es correcto: evita que la misma identidad sea autora y autoridad de entrega.

## Regla

| Situación | Regla |
|---|---|
| PR creado por una persona | Debe aprobarlo otra persona o bot autorizado distinto, si la protección exige revisión. |
| PR creado por un agente con el token de una persona | GitHub lo considera autoría de esa persona; esa misma persona o token no puede autoaprobar. |
| PR creado por un bot oficial | Un maintainer con permisos lo revisa y aprueba. |
| Repo con un solo maintainer y sin revisor real | No usar aprobaciones falsas; usar CI fuerte, pruebas, evidencia y reglas de protección compatibles. |

## Prohibido

- Desactivar la protección de rama solo para mergear rápido.
- Usar una cuenta secundaria como «sello» sin revisión real.
- Forzar push a `main` para evitar la revisión.
- Marcar una revisión automática como aprobación humana si no lo es.
- Usar el resultado de un LLM como permiso de entrega.

## Permitido

- Usar modelos para revisión informativa.
- Usar CI, análisis estático, pruebas y evidencia como señales de confianza.
- Crear una GitHub App o machine user oficial para la autoría técnica, siempre con revisión humana separada.
- Ajustar la protección de rama de forma permanente y documentada cuando el repo tenga un solo maintainer.

## Diseño recomendado

### Repos con separación de roles

1. El agente o bot crea la rama y el PR.
2. La CI ejecuta las pruebas.
3. Se genera la evidencia de revisión.
4. Un maintainer revisa y aprueba.
5. Se mergea solo si GitHub reporta checks verdes y una revisión válida.

### Repos con un solo maintainer

1. El agente crea el PR o la rama de trabajo.
2. `Require a pull request before merging` permanece activo.
3. `Required approvals` es `0` si no existe un segundo maintainer real.
4. Las pruebas son obligatorias y se adjuntan como evidencia.
5. Se permite el merge sin aprobación externa solo si la protección del repo fue diseñada así de forma explícita y permanente.
6. Los cambios de seguridad, instalación o secretos siguen requiriendo pausa y confirmación humana.

Configuración mínima recomendada:

| Regla | Valor |
|---|---|
| Require a pull request before merging | Activado |
| Required approvals | `0` en modo single-maintainer |
| Require status checks to pass | Activado |
| Require conversation resolution | Activado |
| Block force pushes | Activado |
| Block deletions | Activado |

## Criterios de aceptación

- Dado un PR creado por un agente, cuando GitHub exige revisión, entonces no se intenta autoaprobar.
- Dado un repo con protección, cuando un PR no cumple los requisitos, entonces queda bloqueado y documentado.
- Dado un repo con un solo maintainer, cuando no exista revisor real, entonces la política se define de forma explícita y sin aprobaciones falsas.
- Dado un cambio sensible, cuando haya duda de seguridad, entonces se consulta a otra persona antes de entregar.
