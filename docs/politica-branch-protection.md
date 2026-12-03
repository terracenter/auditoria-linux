# Política de protección de ramas

## Objetivo

Mantener entregas seguras en repos con agentes, sin inventar aprobaciones falsas.

## Modo single-maintainer seguro

Cuando el repositorio tiene un solo maintainer real, la protección de `main` se configura así:

| Regla | Valor |
|---|---|
| Require a pull request before merging | Activado |
| Required approvals | `0` |
| Require status checks to pass | Activado |
| Require branches to be up to date before merging | Activado si el flujo lo permite |
| Require conversation resolution | Activado |
| Block force pushes | Activado |
| Block deletions | Activado |

## Por qué las aprobaciones en 0

Si no existe un segundo maintainer real, exigir una aprobación crea una puerta falsa: bloquea el trabajo legítimo o empuja a usar cuentas «sello». Eso no mejora la seguridad.

La seguridad debe venir de evidencia reproducible:

- pruebas verdes (`tests/`);
- pruebas locales corridas por quien mergea;
- revisión del diff antes del merge.

## Prohibido

- Desactivar protecciones temporalmente para mergear rápido.
- Usar cuentas secundarias como sello sin revisión real.
- Autoaprobar PRs creados por la misma identidad.
- Tratar la revisión de un LLM como aprobación humana.

## Cambios de alto riesgo

Pausar y confirmar explícitamente antes de mergear si el PR toca:

- autenticación o autorización;
- secretos o tokens;
- firewall o red pública;
- instalación o despliegue;
- dependencias críticas (por ejemplo, el Lynis vendorizado);
- borrados masivos o cambios irreversibles.
