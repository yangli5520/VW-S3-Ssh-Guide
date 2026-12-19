#pragma once

#include <Arduino.h>
#include <WiFi.h>

// WiFi AP defaults (editable later via Web UI and saved in NVS)
static const char* DEFAULT_AP_SSID = "ID4-S3-Tool";
static const char* DEFAULT_AP_PASS = "id4s3tool888";

// NVS storage namespace
static const char* NVS_NAMESPACE = "id4_s3";

// Hardware pins for ESP32-S3-WROOM-1-N16R8 DevKit
// Note: Native USB-OTG uses GPIO19 (D-) / GPIO20 (D+) automatically via USB.begin()
// Reserved pins (never use): GPIO35-37 (OPI PSRAM), GPIO45/46 (strapping)
static const uint8_t PIN_RGB_LED  = 48;
static const uint8_t PIN_BOOT_BTN = 0;

// RGB brightness cap (0..255) to keep glare and current draw low
static const uint8_t LED_BRIGHTNESS = 20;

// HID typing defaults
static const uint16_t DEFAULT_CHAR_DELAY_MS = 15; // Safe range: 8..40 ms
static const uint8_t  DEFAULT_CONSOLE_MODE  = 0;  // 0=Ctrl+Alt+F1, 1=Alt+F3, 2=None

// WiFi TX power cap to avoid USB port brownouts in car
static const wifi_power_t WIFI_TX_POWER = WIFI_POWER_11dBm;

// Bounded per-epoch retry schedule for Bootloop Rescue
static const uint32_t RESCUE_RETRY_DELAY1_MS      = 4000;
static const uint32_t RESCUE_RETRY_DELAY2_MS      = 10000;
static const uint8_t  RESCUE_MAX_ATTEMPTS_PER_EPOCH = 2;
