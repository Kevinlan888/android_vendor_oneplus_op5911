#
# Copyright (C) 2026 The LineageOS Project
# SPDX-License-Identifier: Apache-2.0
#

# Only a warning: `m fsck.erofs mkfs.erofs` must still work before the image exists.
ifeq ($(wildcard vendor/oneplus/op5911/images/vendor.img),)
$(warning vendor/oneplus/op5911/images/vendor.img is missing - run device/oneplus/op5911/vendor-patch/patch-vendor-image.sh)
endif
