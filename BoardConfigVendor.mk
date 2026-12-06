#
# Automatically generated for OnePlus Ace Racing Edition (PGZ110 / OP5911)
# Prebuilt kernel modules from stock vendor_dlkm
#

VENDOR_KM_PATH := vendor/oneplus/op5911/proprietary/kernel_modules

BOARD_VENDOR_KERNEL_MODULES += $(wildcard $(VENDOR_KM_PATH)/vendor_dlkm/*.ko)
BOARD_VENDOR_KERNEL_MODULES_LOAD := $(strip $(shell cat $(VENDOR_KM_PATH)/vendor_dlkm/modules.load))

BOARD_DO_NOT_STRIP_VENDOR_MODULES := true
