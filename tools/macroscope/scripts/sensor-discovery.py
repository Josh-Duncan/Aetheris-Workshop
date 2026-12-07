#!/usr/bin/env python3
"""Macroscope Gate 5A - Hardware Sensor Discovery Utility."""
import subprocess, re, json
from datetime import datetime, timezone

def run(cmd, timeout=10):
    try:
        r = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)
        return r.stdout, r.stderr, r.returncode
    except subprocess.TimeoutExpired:
        return "", "timeout", 124
    except Exception as e:
        return "", str(e), 1

def jsonl(**fields):
    record = {"timestamp": datetime.now(timezone.utc).isoformat(), **fields}
    print(json.dumps(record, default=str), flush=True)

def main():
    hw = {}
    s, _, _ = run(["system_profiler", "SPHardwareDataType", "-json"])
    if s:
        try:
            hw = json.loads(s)
        except Exception:
            pass
    model = hw.get("SPHardwareDataType", [{}])[0].get("Machine Model", "unknown")
    chip = hw.get("SPHardwareDataType", [{}])[0].get("Processor Name", "unknown")
    print(f"# Hardware: {model}")
    print(f"# Chip: {chip}")
    print()
    print("## Temperature Sensors")
    temps = []
    s, _, _ = run(["ioreg", "-r", "-l", "-c", "AppleARMPMUTempSensor"])
    products = re.findall(r'"Product"\s*=\s*"([^"]+)"', s)
    locations = re.findall(r'"LocationID"\s*=\s*(\d+)', s)
    ids = re.findall(r"id\s+(0x[0-9a-f]+)", s)
    seen = set()
    for i, (p, l) in enumerate(zip(products, locations)):
        key = (p, l)
        if key in seen:
            continue
        seen.add(key)
        temps.append({"type": "AppleARMPMUTempSensor", "product": p, "location_id": l,
            "io_registry_id": ids[i] if i < len(ids) else "unknown",
            "source": "IORegistry (undocumented read-only)",
            "class": "AppleARMPMUTempSensor",
            "value_raw": None, "value_celsius": None,
            "units": "unknown (HID sensor)",
            "confidence": "low - values not exposed as IORegistry properties",
            "readable": False})
    s2, _, _ = run(["ioreg", "-r", "-l", "-c", "AppleEmbeddedNVMeTemperatureSensor"])
    nvme_prods = re.findall(r'"Product"\s*=\s*"([^"]+)"', s2)
    nvme_locs = re.findall(r'"LocationID"\s*=\s*(\d+)', s2)
    for p, l in zip(nvme_prods, nvme_locs):
        temps.append({"type": "AppleEmbeddedNVMeTemperatureSensor", "product": p,
            "location_id": l, "source": "IORegistry (undocumented read-only)",
            "class": "AppleEmbeddedNVMeTemperatureSensor",
            "value_raw": None, "value_celsius": None,
            "units": "unknown (HID sensor)",
            "confidence": "low - values not exposed as IORegistry properties",
            "readable": False})
    s3, _, _ = run(["ioreg", "-r", "-l", "-c", "AppleSmartBattery"])
    bat_temps = re.findall(r'"Temperature"\s*=\s*(-?\d+)', s3)
    for t in bat_temps:
        temps.append({"type": "BatteryTemperature", "product": "gas gauge battery",
            "source": "IORegistry AppleSmartBattery", "class": "AppleSmartBattery",
            "value_raw": t, "value_celsius": float(t) / 100.0 if t else None,
            "units": "Celsius (raw = hundredths)", "confidence": "medium",
            "readable": True})
    for t in temps:
        jsonl(category="temperature_sensor", **t)
    print()
    print("## Fan Sensors")
    s4, _, _ = run(["ioreg", "-r", "-l"])
    fans = re.findall(r"\+-o\s+(\S+)\s+<class\s+(\S+)>", s4)
    fan_found = False
    for n, c in fans:
        if any(x in n.lower() or x in c.lower() for x in ["fan", "tach", "rpm", "cooling", "vent"]):
            jsonl(category="fan_sensor", name=n, class_name=c, source="IORegistry", readable=False)
            fan_found = True
    if not fan_found:
        jsonl(category="fan_sensor", note="No fan/tachometer services or properties found in IORegistry",
              source="IORegistry scan", readable=False, error="no_fan_services_found")
    print()
    print("## SMC Access")
    s5, _, _ = run(["ioreg", "-r", "-l", "-c", "AppleSMC"])
    has_smc = "AppleSMCKeysEndpoint" in s5
    full_reg, _, _ = run(["ioreg", "-r", "-l"])
    hex_keys = re.findall(r'"([A-Z][A-Za-z0-9]{2,3})"\s*=\s*<([0-9a-fA-F]+)>', full_reg)
    key_list = [{"key": k, "raw_hex": v} for k, v in hex_keys if len(v) <= 8]
    jsonl(category="smc_access", apple_smc_endpoint_present=has_smc,
          direct_key_read=False, key_list=key_list)
    print()
    print("## Powermetrics Availability")
    pm = {}
    for sam in ["thermal", "battery", "cpu_power", "gpu_power"]:
        st, er, rc = run(["/usr/bin/powermetrics", "-i", "500", "-n", "1", "--samplers", sam])
        pm[sam] = {"returncode": rc, "error": er.strip()[:200] if er else ""}
    jsonl(category="powermetrics", available=any(v["returncode"] == 0 for v in pm.values()),
          samplers=pm)
    print()
    print("## Sysctl Thermal Keys")
    s6, _, _ = run(["sysctl", "hw"])
    tk = [l.strip() for l in s6.split("\n") if any(x in l.lower() for x in ["thermal", "temp", "smc", "fan", "power", "pmu"]) and l.strip()]
    jsonl(category="sysctl_thermal", keys=tk)
    print()
    jsonl(category="summary",
          hw_model=model, hw_chip=chip,
          total_temp_sensor_types=len(temps),
          readable_temp_sensors=sum(1 for t in temps if t["readable"]),
          total_fan_entries=sum(1 for n, c in fans if any(x in n.lower() or x in c.lower() for x in ["fan", "tach", "rpm", "cooling", "vent"])),
          readable_fan_entries=0,
          powermetrics_requires_sudo=not any(v["returncode"] == 0 for v in pm.values()),
          apple_smc_present=has_smc,
          sysctl_thermal_keys=len(tk))

if __name__ == "__main__":
    main()
