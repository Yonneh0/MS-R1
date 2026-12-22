/*
 * Layout dumper for the PMCF struct - NOT vendor code.
 *
 * Purpose: print the authoritative field offsets/sizes of pm_export_config_crc_t by
 * asking the compiler, so tooling never hard-codes a guessed block map. The vendor
 * header is included verbatim from the board tree (MGP1WSB == MS-R1).
 *
 * Build & run (offline, no board access):
 *   clang -O0 -I. -o pmcf_layout pmcf_layout.c && ./pmcf_layout
 */
#include <stdio.h>
#include <stddef.h>
#include "pm_export_config.h"

#define P(name, member) \
    printf("%-22s off %5zu  size %5zu\n", name, offsetof(pm_export_config_crc_t, member), sizeof(((pm_export_config_crc_t *)0)->member))

int main(void)
{
    printf("sizeof(pm_export_config_crc_t)      = %zu\n", sizeof(pm_export_config_crc_t));
    printf("sizeof(pm_export_config_t)          = %zu\n", sizeof(pm_export_config_t));
    printf("sizeof(config_data_t)               = %zu\n", sizeof(config_data_t));
    printf("sizeof(DPM_PWR_RAIL_CFG)            = %zu\n", sizeof(DPM_PWR_RAIL_CFG));
    printf("sizeof(pm_config_pmic_t)            = %zu\n", sizeof(pm_config_pmic_t));
    printf("sizeof(pm_config_pvt_t)             = %zu\n", sizeof(pm_config_pvt_t));
    printf("sizeof(dvfs_opp_t)                  = %zu\n", sizeof(dvfs_opp_t));
    printf("sizeof(domain_opp_config_t)         = %zu\n", sizeof(domain_opp_config_t));
    printf("sizeof(pm_config_opp_t)             = %zu\n", sizeof(pm_config_opp_t));
    printf("sizeof(rpm_entry_t)                 = %zu\n", sizeof(rpm_entry_t));
    printf("sizeof(pm_config_fan_t)             = %zu\n", sizeof(pm_config_fan_t));
    printf("\nabsolute offsets inside the on-flash sector:\n");
    P("timestamp", timestamp);
    P("length", length);
    P("signature", signature);
    P("crc1", crc1);
    P("crc2", crc2);
    P("pmic_config", config.pmic_config);
    P("pvt_config", config.pvt_config);
    P("opp_config", config.opp_config);
    P("opp_config.opp_valid", config.opp_config.opp_valid);
    P("opp_config.opps[0]", config.opp_config.opps[0]);
    P("fan_config[0]", config.fan_config[0]);
    P("fan_config[1]", config.fan_config[1]);
    P("fan_config[2]", config.fan_config[2]);
    P("log_config", config.log_config);
    P("vmin_config", config.vmin_config);
    P("noc_idle_config", config.noc_idle_config);
    P("spt_config", config.spt_config);
    P("wdt_timeout", config.wdt_timeout);
    P("opp_100M_enable", config.opp_100M_enable);
    P("gpio_config", config.gpio_config);
    P("reserved", config.reserved);
    P("padding", padding);
    return 0;
}
