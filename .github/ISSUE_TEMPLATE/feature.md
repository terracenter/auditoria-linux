---
name: Feature
description: Proponer una mejora funcional acotada.
title: "Feature: "
labels: [feature]
---

## Objetivo


## Usuario beneficiado


## Alcance

### Incluye

- 

### No incluye

- 

## Seguridad

- ¿Cambia lo que el script lee, escribe o envía? Recuerde: auditar es leer, reportar y recomendar.

## Criterios de aceptación

- Dado ..., cuando ..., entonces ...

## Validación esperada

```bash
for t in tests/test-*.sh; do bash "$t" || echo "FALLA: $t"; done
```

## Documentación a actualizar

- [ ] README
- [ ] README.en.md
- [ ] CHANGELOG.md
