# Estándar de presentación en GitHub

Este estándar define cómo debe verse el repositorio en GitHub.

## Objetivo

Que el repositorio sea entendible y profesional en menos de 60 segundos:

1. Qué es.
2. Para quién es.
3. Estado real.
4. Cómo probarlo.
5. Cómo se opera.
6. Qué está pendiente.
7. Cómo contribuir o auditar cambios.

## README mínimo profesional

Todo `README.md` debe incluir:

- selector de idioma arriba si existe traducción;
- badges de licencia, estado y stack;
- título claro;
- descripción corta;
- tabla de estado actual;
- instalación o quickstart verificable;
- estructura resumida;
- enlaces a ROADMAP, CHANGELOG, SECURITY y `docs/`;
- licencia.

## ROADMAP

Debe indicar:

- visión;
- principios no negociables;
- estado actual;
- fases con checkboxes;
- bloqueos activos;
- política de actualización.

No se marca una fase como completa si no existe un PR o issue mergeado o cerrado que lo respalde.

## CHANGELOG

Debe registrar los cambios relevantes, incluso si todavía no hay release formal:

- comandos y opciones nuevas;
- cambios de seguridad;
- cambios de instalación;
- decisiones de diseño;
- documentación obligatoria actualizada.

## SECURITY

Debe explicar:

- cómo reportar vulnerabilidades;
- qué no debe subirse a git;
- estado de soporte;
- si el proyecto toca producción, credenciales o hosts remotos.

## CONTRIBUTING

Debe exigir:

- PRs, no commits directos a `main`;
- pruebas cuando aplique;
- documentación actualizada o `Docs: no aplica` justificado;
- respeto a la licencia y a la atribución.

## Plantillas de GitHub

El repositorio mantiene:

- `.github/pull_request_template.md`;
- plantilla de issue de bug;
- plantilla de issue de feature;
- plantilla de issue de documentación.

## Diagrama

El repositorio incluye un diagrama de su flujo en `docs/` (fuente `.html` y render `.svg`), enlazado desde el `README`. Se actualiza en el mismo cambio que modifique el flujo.

## Regla permanente

Un issue, PR o entregable no se considera cerrado hasta que la documentación correspondiente esté actualizada y verificable en GitHub, o hasta que el PR justifique explícitamente por qué no aplica.
