# T9 addendum — what string mali_kbase actually passes to thermal_zone_get_zone_by_name (auditor-b, 2026-12-21)

Source of truth: `cixtech/cix_opensource__gpu_kernel@cix_p1_k6.6_master` (vendor kmd, 6.6.89
lineage ≈ the board's r53p0 DDK) cross-checked against `Sky1-Linux/cix-gpu-kmd@main` (r54p1).
All paths below are `drivers/gpu/arm/midgard/…` in those trees.

## (a) The calling function and the exact name expression
`ipa/mali_kbase_ipa_simple.c` — `kbase_simple_power_model_recalculate()` (:291-369):
```c
300  if (!strnlen(model_data->tz_name, sizeof(model_data->tz_name))) { … "No thermal zone specified…" }
305  } else {
306      char tz_name[THERMAL_NAME_LENGTH];
307      u32 string_len = strscpy(tz_name, model_data->tz_name, sizeof(tz_name));
…
321      mutex_unlock(&model->kbdev->ipa.lock);
322  #if IS_ENABLED(CONFIG_THERMAL_ACPI)
323      if (has_acpi_companion(model->kbdev->dev))
324          tz = thermal_acpi_get_thermal_zone_by_name(to_acpi_device_node(model->kbdev->dev->fwnode), tz_name);
325      else
326  #endif
327          tz = thermal_zone_get_zone_by_name(tz_name);
…
331      if (IS_ERR_OR_NULL(tz)) { pr_warn_ratelimited("Error %d getting thermal zone '%s', not yet ready?\n", …); return -EPROBE_DEFER; }
```
The name passed is the local `tz_name` (:306), filled by `strscpy(tz_name, model_data->tz_name, …)`
(:307) from the struct field `model_data->tz_name`. This matches the board .ko disassembly
exactly: `mov x1,x20` (x20 = `model_data->tz_name`), `mov x2,#0x14` (0x14 = 20 =
`THERMAL_NAME_LENGTH`), `bl strscpy`, then `bl thermal_zone_get_zone_by_name`. The shipped .ko
calls the **generic** `thermal_zone_get_zone_by_name` (:327), i.e. the `#if
IS_ENABLED(CONFIG_THERMAL_ACPI)` ACPI branch (:322-326, `thermal_acpi_get_thermal_zone_by_name`)
is **compiled out** in that build — so either `CONFIG_THERMAL_ACPI` is unset in the 6.6.10 vendor
kernel or `thermal_acpi_get_thermal_zone_by_name` does not exist there. (I cannot confirm which
from source alone; the disasm is the evidence that the generic path is what runs.)

## (b) Where `tz_name` is populated — firmware/DT-derived, not compiled in
- Field: `char tz_name[THERMAL_NAME_LENGTH]` in `struct kbase_ipa_model_simple_data`
  (`mali_kbase_ipa_simple.c:98`, struct :94-104). kzalloc'd → starts empty (`kbase_simple_power_model_init` :261-289).
- Set by: `kbase_ipa_model_add_param_string(model, "thermal-zone", model_data->tz_name, sizeof(…), true)`
  (`mali_kbase_ipa_simple.c:248-249`) inside `add_params()` (:228) ← `kbase_simple_power_model_init` (:281).
- Population logic: `kbase_ipa_model_add_param_string` (`mali_kbase_ipa.c:183-220`):
  - **ACPI path** (`has_acpi_companion(kbdev->dev)` true, :190): `fwnode =
    device_get_named_child_node(kbdev->dev, "power_model")` (:191); `fwnode_property_read_string(fwnode, "thermal-zone", &string_prop_value)` (:192); on success `strscpy(addr, string_prop_value, size)` (:212, origin "DT").
  - **DT path** (else, :193-195): `of_property_read_string(model_dt_node, "thermal-zone", &string_prop_value)`.
  - Missing property + `dt_required` (true for thermal-zone): `strscpy(addr, "", size)` (:204) → empty, warn "no DT entry", err reset 0.
- So the value is read at runtime from the **GPU device's `power_model` child node's
  `thermal-zone` property** (firmware `_DSD` on ACPI; DT node on DT boards). It is **not** a
  compiled-in platform-config string, **not** a module param, **not** userspace (the param is also
  debugfs-writable after init, but the initial value comes from firmware/DT).
- **Why `strings` sees no `tzgt`:** "tzgt" is firmware data, never a literal in the .ko. The .ko
  contains the *key* `"thermal-zone"` (the property name passed to `fwnode_property_read_string`),
  which is why that string is present and "tzgt"/"acpitz" are absent — exactly as measured.

## (c) Which path exists on ACPI/UEFI (no DT), and the empty-value mapping
- On this MS-R1 the **ACPI path** (:190-192) is the one taken (`has_acpi_companion` true). The DT
  path (:193-195) is not reached. Value on MS-R1 = **"tzgt"**, from the GPU device's firmware
  property (defect-1 doc: DSDT `Package { "thermal-zone", "tzgt" }`; board log "Error -19 getting
  thermal zone 'tzgt'").
- If the `power_model` child / `thermal-zone` property is absent: `fwnode_property_read_string`
  errors, `dt_required` → `strscpy(addr,"",size)` (:204) → `tz_name` empty → recalculate :300
  `!strnlen` true → **"No thermal zone specified, will use the default temperature value of 55000"**
  (:302-304), `gpu_tz=NULL`, **no lookup attempted**.
- The **"Error %d getting thermal zone '%s'"** string (:332-334) is hit only when `tz_name` is
  non-empty but the lookup returns `IS_ERR_OR_NULL` → returns `-EPROBE_DEFER` (:335). **This is the
  board's case** (tz_name="tzgt", lookup fails, -ENODEV=-19).
- **"Error reading temperature for gpu thermal zone: %d"** (:161-163, `poll_temperature`) is a
  third, distinct case: zone found, but `thermal_zone_get_temp` failed.
- Mapping: empty → "No thermal zone specified"; non-empty + lookup-fail → "Error %d getting
  thermal zone"; found + read-fail → "Error reading temperature".

## (d) Is `ipa.configured_model` ever non-NULL without a successful zone lookup? — YES; zone lookup is NOT the cause of it staying NULL
`kbase_ipa_init` (`mali_kbase_ipa.c:293-352`):
- :306 `ops = kbase_ipa_model_ops_find(kbdev, KBASE_IPA_FALLBACK_MODEL_NAME)` ("mali-simple-power-model");
  :308 `default_model = kbase_ipa_init_model(kbdev, ops)`; :314 `fallback_model = default_model`.
- :315 reads `"ipa-model"` (DT) else infers from GPU-ID (:318); :326-338 sets
  **`configured_model`** = named model (:328), or falls back to `default_model` if that fails (:334),
  or = `default_model` when no named model (:337).
- **None of these perform a thermal-zone lookup.** `kbase_ipa_init_model` → `ops->init` =
  `kbase_simple_power_model_init` (kzalloc + poll kthread + add_params) — it does **not** call
  `recalculate`. The zone lookup lives only in `kbase_simple_power_model_recalculate`, invoked
  separately/later.
- `configured_model` is NULLed only in `kbase_ipa_term_locked` (:287), reached on init error
  (:343-344) when the **fallback** simple model's `kbase_ipa_init_model` returns NULL (:308-312,
  `err=-EINVAL`).
- **Conclusion:** the DDK sets `configured_model` non-NULL without any (successful or otherwise)
  thermal-zone lookup. The zone lookup is **not** the upstream cause of `configured_model` staying
  NULL. Defect 2 (a `configured_model` NULL-deref in the work handler) is reachable
  **independently** of the zone lookup: it requires IPA *init* failure (fallback model init failed /
  `kbase_ipa_init` errored), not a zone-name miss. A zone-name miss (defect 1) leaves
  `configured_model` **non-NULL** (simple model configured; `recalculate` returns -EPROBE_DEFER
  without clearing it). So defects 1 and 2 are separable: 0042 fixes defect 1's name resolution;
  the cix-gpu-kmd `if (!configured_model) return;` guard fixes defect 2's NULL case.
- **Cannot determine from source:** which state the board was actually in at panic
  (configured_model NULL vs non-NULL) — needs board/pstore; and whether the board's "IPA
  initialization failed" log line reflects `kbase_ipa_init` returning error or is downstream of the
  recalculate -EPROBE_DEFER — a log-sequence question, not a source question.

## (e) What `thermal_zone_get_zone_by_name` compares — `tz->type`, case-insensitive
6.6.89 BSP `drivers/thermal/thermal_core.c:1507-1532`; upstream torvalds v6.6
`drivers/thermal/thermal_core.c:1492-1518` (identical): `if (!strncasecmp(name, pos->type,
THERMAL_NAME_LENGTH))` (:1517 / upstream :1502). It compares **`pos->type`** — the zone's *type*
string (the `type` argument to `thermal_zone_device_register_with_trips`) — with **`strncasecmp`**
(case-insensitive), not `strcmp`, and not `tzp`/device-name/path. `found==0`→`-ENODEV`;
`found>1`→`-EEXIST` (:1524-1528). **Therefore a shim zone registered with type `tzgt` satisfies a
lookup for `tzgt` regardless of the zone's device name/path** — confirmed.

## Bottom line for the published 0042 conclusion — it is CORRECT, mechanism now proven
- The runtime string kbase passes is the **firmware/GPU-zone name "tzgt"** (read from the GPU
  device's `power_model`/`thermal-zone` firmware property), **not empty, not DT-derived on this
  ACPI board**.
- The lookup matches zone **type** case-insensitively (`strncasecmp` on `pos->type`).
- **Without 0042:** firmware TZGT zone type = `"acpitz"` → `"tzgt"` vs `"acpitz"` no match →
  `-ENODEV` (the observed -19). The `tzgt` shim (type `tzgt`) is what satisfies the lookup →
  **shim is load-bearing today**.
- **With 0042:** firmware TZGT zone type = `"TZGT"` (the AML object name) →
  `strncasecmp("tzgt","TZGT")==0` → match → kbase resolves the firmware zone → **shim unnecessary
  for name resolution**.
- Caveats: (1) 0042 is **not** in the 6.6.89 BSP (hardcoded `"acpitz"`, `drivers/acpi/thermal.c:823`),
  so it must be applied/backported; (2) the match relies on the lookup being case-insensitive —
  `"TZGT"` vs `"tzgt"` works only because of `strncasecmp`; (3) 0042 fixes defect 1's name
  resolution only — defect 2 (`configured_model` NULL-deref) is a separate IPA-init-failure path
  that 0042 does not address (the cix-gpu-kmd guard does); (4) live-boot confirmation of the
  resulting `type` string is still cheap insurance.