# Roadmap — auditoria-linux

## Estado

| Fase | Contenido | Estado |
|---|---|---|
| 1 | `auditar-host.sh` 0.13.1 (lanzador para N1, un solo comando) y `auditoria-root-acceso.sh` 0.13.1: menú de 9 pasos, solo lectura, CIS L2, Lynis vendorizado y verificado; el paso 1 detecta FreeIPA, Zabbix agent y cliente GLPI; el paso 2 reporta los usuarios con acceso y marca BANDERA ROJA solo si root está activo; el paso 8 es el informe de actividad de 30 días; aviso de responsabilidad al iniciar | Hecho (en `main`, `[BORRADOR]`: lanzador validado con SSH real hasta 0.2.0; banderas y paso 8 sin medir con root real) |
| 2 | Documentación: README para N1, CHANGELOG, VERSION, manual y ROADMAP | En proceso |
| 3 | Validación en campo: primer host con root real (en proceso), CentOS 7, Debian 12, huella CISOfy, fechas EOL | Pendiente |
| 4 | Auditoría host por host (nota con checklist por host) | Pendiente |
| 5 | Consolidar resultados y mejorar la plantilla | Pendiente |

## Criterio

CIS Level 2; referencias DISA STIG, Lynis y OpenSCAP. Controles: SSH hardening, firewall, Fail2ban (una jaula por servicio protegible), hardening de root. Prioridad P0: quién habilitó root.

## Criterios de aceptación

- **Dado** el script en un host con root real, **cuando** se ejecuta la opción `a`, **entonces** `MANIFEST.txt` del paquete muestra `pasos_sin_ejecutar=ninguno` y `sha256sum -c` da OK.
- **Dado** el paquete de un host, **cuando** se analiza contra CIS L2, **entonces** el informe del host lista hallazgos P0/P1/P2 con evidencia `[V]` y declara si «quién habilitó root» es atribuible o INDETERMINADO.
- **Dado** una corrección aprobada, **cuando** se aplica, **entonces** el comando que fallaba se re-ejecuta y su salida queda en el informe del host.

## Reglas

- Todo se valida con evidencia del host; lo no validado se marca `[D]`.
- Correcciones en el host solo con aprobación del responsable.
- Ninguna deuda sin tarea registrada en el proyecto.
