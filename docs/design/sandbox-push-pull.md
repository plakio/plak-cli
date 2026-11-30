# Push/pull entre sitios locales y sandboxes

**Estado:** diseño propuesto  
**Decisión:** Opción B — API de transferencia HTTP en `sandbox.plak.io`; sin SSH para usuarios.  
**Repos afectados:** `plakio/sandbox` (API y ejecución server-side), `plakio/plak-cli` (UX y transferencia).  
**Panel:** sin cambios funcionales en esta fase.

## 1. Contexto

`plak push` y `plak pull` mueven un sitio WordPress completo (archivos + base de datos)
entre un sitio local y un remoto. Hoy el único transporte es SSH y el remoto debe ser
un host con shell, WP-CLI, cliente MySQL y herramientas de archivo.

Los sandboxes son sitios WordPress desechables creados por `sandbox.plak.io` en
servidores ServerAvatar. No son sitios del panel, no tienen una relación SSH con el
panel y la API pública solo devuelve credenciales de WordPress y base de datos.
ServerAvatar crea un system user por sitio, aislado a nivel de archivos, pero es un
VPS compartido: no es un contenedor ni una VM.

La opción A (SSH efímero por sitio) reutiliza el motor actual, pero expone shell a
usuarios gratis/anónimos y no permite garantizar con la API documentada de
ServerAvatar las condiciones mínimas de seguridad:

- opciones `restrict`/`no-port-forwarding` en la clave;
- autenticación solo por clave (el toggle de password login es del servidor, no por usuario);
- host key pinning en el CLI;
- monitoreo de abuso por sandbox.

Por eso se elige la opción B: el servicio Sandbox ejecuta la exportación/restauración
del lado servidor y el CLI solo sube/descarga un ZIP por HTTPS. No hay shell ni claves
SSH para el usuario.

## 2. Objetivos

- Permitir `plak push` (local → sandbox) y `plak pull` (sandbox → local) sin SSH.
- Mantener el sitio local como unidad: los sandboxes son destinos remotos, no sitios locales.
- Reutilizar el motor local de backup/restore (`plak-go.sh`) y el formato ZIP existente.
- Soportar el flujo: local → sandbox (cliente revisa) → local → producción.
- Ser seguro para usuarios gratis/anónimos: sin shell, con cuotas, validación y auditoría.
- No duplicar el motor de transferencia en el CLI.

## 3. No objetivos

- `plak sandbox push` como comando separado. La conexión es `plak sandbox link`; la
  transferencia sigue siendo `plak push`/`plak pull`.
- Transferencia directa sandbox → producción. Siempre pasa por el sitio local.
- Transferencia iniciada desde el panel o aprobación formal del cliente en el panel.
- Sincronización en tiempo real. Son snapshots.
- Sitios locales estáticos: un sandbox es WordPress; `push` a sandbox requiere un sitio local WordPress.

## 4. Flujo de usuario

```bash
# 1. Crear el sandbox (local o panel)
plak sandbox create demo --duration 7d

# 2. Vincular el sitio local al sandbox (destino activo)
plak sandbox link demo mysite

# 3. Enviar el sitio local al sandbox
plak push mysite

# 4. El cliente revisa el sandbox en /s/<uuid> o en el panel
#    Si el cliente hizo cambios, traerlos al local:
plak pull mysite

# 5. Cambiar el destino a producción y enviar
plak remote attach production mysite
plak push mysite

# 6. Limpiar el vínculo del sandbox cuando ya no se use
plak sandbox unlink mysite
```

`plak sandbox link` es idempotente: si el vínculo ya existe para el mismo sandbox,
solo reactiva el destino. No hay claves que volver a autorizar en B.

## 5. Modelo de destino

- `.remote` sigue siendo el puntero al destino activo del sitio local.
- `plak sandbox link <sandbox> <sitio-local>`:
  - escribe `.sandbox-link` (modo `600`) con UUID, subdominio, dominio, URL,
    expiración, alias remoto y timestamps;
  - escribe `.remote` con un alias local `sandbox-<subdominio>` (sin bloque SSH).
- `plak push`/`plak pull` comprueban primero si `.remote` coincide con un
  `.sandbox-link`. Si coincide, usan la API HTTP. Si no, siguen el flujo SSH actual.
- `plak remote attach production mysite` sobrescribe `.remote`; el vínculo del
  sandbox queda dormido. `plak sandbox link` lo reactiva.
- `plak sandbox unlink mysite` elimina `.sandbox-link` y, si `.remote` apunta al
  sandbox, también elimina `.remote`.
- `plak panel link`/`plak_panel_revalidate_link` deben ignorar un `.panel-link`
  cuando el destino activo es un sandbox (vínculo dormido), sin romper el flujo
  manual existente.

El UUID es una capability: se guarda en `.sandbox-link` con permisos `600`. No se
guardan tokens, claves privadas ni passwords.

## 6. API de transferencia (sandbox.plak.io)

Base: `https://sandbox.plak.io/api/v1/public/sites/{uuid}`  
Autenticación: UUID capability (igual que `show`/`login`). HTTPS obligatorio.  
Todas las respuestas: `Cache-Control: no-store`, `X-Robots-Tag: noindex`, sin CORS.

### 6.1 Crear transferencia

`POST /transfers`

```json
{
  "direction": "export",
  "size_bytes": 123456,
  "sha256": "…",
  "filename": "mysite.zip"
}
```

- `direction=export`: no requiere `size_bytes`/`sha256`/`filename`.
- `direction=import`: requiere tamaño, checksum y nombre; el servicio valida límites
  antes de aceptar.
- Respuesta `202`:

```json
{
  "success": true,
  "transfer": {
    "id": "trf_…",
    "direction": "import",
    "status": "awaiting_upload",
    "upload_url": "https://sandbox.plak.io/api/v1/public/sites/{uuid}/transfers/{id}/upload?token=…",
    "upload_expires_at": "…",
    "expires_at": "…"
  }
}
```

- `409 transfer.busy` si ya hay una transferencia activa para el sandbox.
- `422 sandbox.not_active` / `sandbox.expiring` si está inactivo o le quedan menos
  de `min_remaining_minutes` (15 por defecto).
- `413 upload.too_large` con `max_upload_bytes`.
- `429` con `Retry-After`.

### 6.2 Subir un import

`PUT /transfers/{id}/upload?token=…`

- `Content-Type: application/zip`.
- Streaming a un directorio privado; no se carga en memoria.
- Valida `Content-Length` (o un tope duro mientras lee), tamaño y SHA-256.
- `202` al terminar; encola el restore.
- `422 upload.checksum_mismatch`, `413 upload.too_large`, `410 upload.expired`.

### 6.3 Consultar estado

`GET /transfers/{id}`

```json
{
  "success": true,
  "transfer": {
    "id": "trf_…",
    "direction": "export",
    "status": "ready",
    "size_bytes": 123456,
    "sha256": "…",
    "download_url": "https://…/transfers/{id}/download?token=…",
    "download_expires_at": "…",
    "error": null
  }
}
```

Estados: `pending`, `awaiting_upload`, `queued`, `validating`, `backing_up`,
`exporting`, `restoring`, `verifying`, `ready`, `completed`, `failed`, `expired`,
`cancelled`.

### 6.4 Descargar un export

`GET /transfers/{id}/download?token=…`

- Token firmado, TTL 15 min, uso limitado.
- Streaming del ZIP; `Content-Disposition: attachment`; `no-store`.
- El archivo se elimina al descargarlo o al vencer.

### 6.5 Cancelar/limpiar

`DELETE /transfers/{id}` — cancela si aún no empezó y elimina temporales.  
La expiración/borrado del sandbox cancela transferencias activas y limpia archivos.

### 6.6 Límites

`GET /transfers/limits` (público, mismo UUID) para que el CLI valide antes de subir:

```json
{
  "success": true,
  "limits": {
    "max_upload_bytes": 268435456,
    "max_uncompressed_bytes": 1073741824,
    "max_files": 50000,
    "max_compression_ratio": 100,
    "imports_per_hour": 4,
    "exports_per_hour": 6,
    "concurrent": 1
  }
}
```

Valores en `config/sandbox.php` y `.env`; configurables. Límites iniciales para
usuarios gratis/anónimos; se pueden ampliar para cuentas del panel en el futuro.

## 7. Ejecución server-side

El servicio Sandbox ya tiene acceso root a los servidores ServerAvatar para instalar
plugins. Se reutiliza ese acceso, pero **solo para ejecutar un wrapper confiable**;
nunca se ejecuta código subido por el usuario.

- Wrapper fijo `/usr/local/bin/plak-sandbox-transfer`, root:root `755`, con
  subcomandos `diagnose`, `export`, `import`. Instalado por despliegue, no por request.
- Helper fijo `/usr/local/lib/plak/plak-go.sh`, root:root `755`, versión pinneada y
  checksum verificado. El CLI no sube ni ejecuta su helper en el sandbox.
- El wrapper corre como el system user del sitio (`sudo -u <user> -H`), nunca como root
  para la operación de archivos/DB. Root solo mueve el ZIP a/desde el directorio privado
  y ejecuta el wrapper.
- Directorio de transferencia fuera del web root: `/home/<user>/.plak-transfer/<id>/`
  modo `700`; el ZIP final se mueve a un store privado del servicio para descarga.
- Nunca interpolar rutas, URLs o nombres enviados por el cliente en un shell. El wrapper
  recibe argumentos validados y usa `escapeshellarg`; el cliente no elige el path.
- WP-CLI: verificar `wp --info` como el system user; si falta, instalar una versión
  pinneada en `/usr/local/bin/wp` y usar el PHP CLI del sitio.
- Herramientas: `wp`, `mysql`, `mysqldump`, `zip`, `unzip`, `tar`, `openssl`.
  `POST /transfers` o el job fallan con `tools.missing` si no están.

### 7.1 Export (pull)

1. Job `ExportSandboxSite`.
2. `cd <wp_path> && bash /usr/local/lib/plak/plak-go.sh backup . --quiet --format=filename`.
3. Mover el ZIP a un store privado; calcular tamaño y SHA-256.
4. Estado `ready`; URL firmada.
5. El CLI descarga y restaura localmente con el motor existente.

### 7.2 Import (push)

1. Job `RestoreSandboxImport`.
2. Validar el ZIP antes de tocar nada (ver §8).
3. Crear un backup previo del sandbox en el store privado (rollback).
4. `cd <wp_path> && bash /usr/local/lib/plak/plak-go.sh migrate --url=<zip> --update-urls --destination-home=<site_url> --destination-siteurl=<site_url>`.
5. Verificar `wp core is-installed`, `wp option get home/siteurl` y HTTP 200.
6. Si falla, intentar restaurar el backup previo; marcar `failed` con código seguro.
7. Borrar temporales; el backup previo se conserva hasta confirmar o vence.

## 8. Validación y seguridad

### 8.1 ZIP

- Abrir con `ZipArchive`; rechazar:
  - rutas absolutas, `..`, `\`, NUL o entradas fuera del root;
  - symlinks/hardlinks;
  - más de `max_files` entradas;
  - tamaño descomprimido total > `max_uncompressed_bytes`;
  - ratio de compresión > `max_compression_ratio`;
  - ZIP cifrado o corrupto.
- Exigir `wp-config.php` y `wp-content/` en el backup; encontrar un `.sql` no vacío.
- Rechazar SQL con sentencias peligrosas: `CREATE USER`, `GRANT`, `REVOKE`,
  `LOAD DATA`, `INTO OUTFILE`, `INTO DUMPFILE`, `SET GLOBAL`, `INSTALL PLUGIN`,
  `SHUTDOWN`.
- Verificar SHA-256 y tamaño declarados.

### 8.2 Aislamiento

- El system user del sitio está aislado a nivel de archivos por ServerAvatar.
- El usuario de BD del sitio no debe tener `FILE`, `SUPER` ni privilegios globales.
- Acceso al store privado solo root/servicio; nunca bajo el web root.
- El wrapper y el helper son root-owned; el system user no puede modificarlos.
- El job corre con un lock por sitio; una sola transferencia activa.

### 8.3 API

- UUID capability; nunca loggear el UUID en claro (hash corto en logs).
- Rate limit por UUID/IP; `Retry-After` en 429.
- Tokens de subida/descarga firmados, TTL corto, uso limitado.
- `no-store`, sin CORS, sin listados.
- Auditar: `transfer_id`, `site_id`, dirección, tamaño, estado, duración, IP,
  fingerprint del request; nunca contenido, tokens ni passwords.
- Feature flag `SANDBOX_TRANSFERS_ENABLED` y comando/kill switch para deshabilitar.
- Cloudflare/WAF/rate limiting delante de `sandbox.plak.io`.

### 8.4 Ciclo de vida

- Rechazar transferencias si `expires_at` < `min_remaining_minutes`.
- Expiración/borrado: cancelar transferencias, borrar temporales y marcar `expired`.
- El panel puede borrar un sandbox; el servicio responde con error claro si hay una
  transferencia activa o la cancela y limpia.
- La eliminación de la aplicación ServerAvatar elimina el system user; no hay claves
  SSH que revocar en B.

### 8.5 Riesgo residual

- El sandbox ya ejecuta PHP arbitrario como el system user del sitio. B no elimina
  ese riesgo; evita añadir shell/SSH. Un ZIP/SQL malicioso se acota con validación,
  cuotas y usuario de BD restringido, pero el sandbox sigue siendo un entorno de
  ejecución desechable en un VPS compartido. Si se necesita aislamiento fuerte,
  el siguiente paso es contenedores/VMs por sandbox, fuera de este diseño.

## 9. CLI

### 9.1 Comandos

```bash
plak sandbox link <sandbox> <sitio-local> [--yes] [--json]
plak sandbox unlink <sitio-local> [--yes]
plak sandbox links [--json]
```

- `link`: resuelve el sandbox por subdominio/UUID/URL o por el panel; valida
  `GET /sites/{uuid}` (activo, no vencido, dominio correcto); escribe
  `.sandbox-link` y `.remote`; verifica que el sitio local sea WordPress.
- `unlink`: elimina `.sandbox-link`; si `.remote` apunta al sandbox, lo elimina;
  cancela transferencias activas si se conoce el ID.
- `links`: lista vínculos locales, destino activo y expiración.

No se crea `plak sandbox push`: `push`/`pull` ya son los verbos de transferencia y
`sandbox link` es la conexión. Un alias futuro podría llamar internamente a
`plak push`, pero no debe duplicar el motor.

### 9.2 Integración en push/pull

- `plak_sandbox_active_link <sitio>` lee `.remote` y `.sandbox-link`; devuelve el
  vínculo solo si `.remote` coincide.
- `plak_sandbox_revalidate_link`:
  - `GET /sites/{uuid}`: estado, expiración, dominio;
  - `GET /transfers/limits`: límites;
  - si expiró, cambió de dominio o está por vencer: error claro, nada se ejecuta;
  - nunca cae en silencio al flujo SSH ni elige otro destino.
- `plak push`:
  - si hay vínculo de sandbox activo: valida sitio local WordPress, revalida,
    crea el backup local con el motor existente, crea el import, sube con progreso,
    hace polling y reporta.
  - si no: flujo SSH actual sin cambios.
- `plak pull`:
  - si hay vínculo de sandbox activo: revalida, crea el export, descarga, valida
    ZIP/SQL, restaura localmente con el motor existente (backup local previo).
  - si no: flujo SSH actual sin cambios.
- `plak_panel_revalidate_link`: si el destino activo es un sandbox, el `.panel-link`
  está dormido y no debe bloquear; conservar el comportamiento actual para el resto.
- Mantener confirmaciones destructivas, `--yes`, `--dry-run` solo static, y mensajes
  que distingan fallo de transporte, validación, expiración y restauración.

### 9.3 Cliente HTTP

- Reutilizar `PLAK_SANDBOX_URL`, `curl` y `python3` (dependencias actuales de `plak sandbox`).
- Subida con `curl -T` o `--data-binary`, streaming, `--progress-bar` opcional.
- Descarga con `curl -fL`, verificando tamaño y SHA-256.
- Polling con backoff; respetar `Retry-After`.
- Helpers de checksum (`sha256sum`/`shasum -a 256`).
- Temporales con `mktemp -d` y trap de limpieza.
- `--json` para automatización; errores accionables.

### 9.4 Pruebas

- `tests/sandbox-transfer.sh` con un servidor HTTP stub:
  - link/unlink, vínculo dormido, revalidación;
  - push/pull happy path;
  - sandbox vencido, 409 busy, 413 too large, checksum mismatch, transfer failed;
  - fallback SSH intacto cuando no hay vínculo.
- Regresión: `tests/sandbox.sh`, `tests/panel-migrate.sh`, `tests/panel-link.sh`,
  `tests/static-transfer.sh`, `tests/migration.sh`, `tests/smoke.sh`.

## 10. Panel

Sin cambios funcionales para el MVP:

- Ya crea, lista, sincroniza, abre y hace login de sandboxes.
- `Api\SandboxSiteResource` ya expone `uuid` para que el CLI resuelva sandboxes
  creados en el panel.
- La CLI llama directamente a `sandbox.plak.io` con el UUID; no necesita token ni
  scope nuevo del panel.
- El panel sigue siendo la vista del cliente; no inicia ni firma transferencias.

Follow-ups opcionales, fuera de este alcance:

- Mostrar estado de la última transferencia en el detalle del sandbox.
- Estado de aprobación del cliente.
- Transferencia iniciada desde el panel.

## 11. Fases

1. **Export/pull:** API de export, descarga firmada, CLI `pull` desde sandbox.
   Menor riesgo; permite rescatar cambios del cliente.
2. **Import/push:** API de import, validación, backup previo, restore y rollback;
   CLI `push` a sandbox. Requiere revisión de seguridad y límites.
3. **Pulido:** progreso, métricas, ajuste de cuotas, documentación.

El flag `SANDBOX_TRANSFERS_ENABLED` permite habilitar export primero e import después.

## 12. Criterios de aceptación

### Sandbox

- [ ] `POST /transfers`, `PUT upload`, `GET status`, `GET download`, `DELETE` implementados.
- [ ] Export genera un ZIP válido y descargable; limpieza por TTL.
- [ ] Import valida ZIP/SQL, crea backup previo, restaura, verifica y hace rollback.
- [ ] Sin shell ni claves SSH expuestas; helper/wrapper root-owned.
- [ ] Rate limits, cuotas, 409/413/422/429, auditoría y `no-store`.
- [ ] Expiración/borrado cancela transferencias y limpia temporales.
- [ ] Tests de feature con filesystem/SSH falsos; no llamar a ServerAvatar real.

### CLI

- [ ] `plak sandbox link/unlink/links` para sandboxes locales y del panel.
- [ ] `plak push`/`pull` detectan el vínculo y usan HTTP; SSH intacto sin vínculo.
- [ ] Revalidación bloquea vencido/dominio cambiado/por vencer sin fallback silencioso.
- [ ] Progreso, errores accionables, `--yes`, `--json`.
- [ ] `.sandbox-link` 600; sin secretos.
- [ ] Tests y docs actualizados.

## 13. Riesgos y preguntas abiertas

- Límite de subida vs `client_max_body_size`/`post_max_size`; definir 256 MB o chunked.
- Disponibilidad de WP-CLI y PHP CLI correcto en los servidores ServerAvatar.
- Privilegios del usuario de BD; `LOAD DATA`/`FILE` y `secure_file_priv`.
- Espacio en disco de los sandboxes; cuotas por servidor.
- Carrera expiración/borrado durante una transferencia.
- Abuso del endpoint gratis: límites por UUID/IP y WAF.
- Aprobación del cliente/estado en el panel: fuera de alcance.
