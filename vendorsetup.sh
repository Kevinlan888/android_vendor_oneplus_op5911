# Assemble OplusCamera.apk & OnePlusGallery.apk from split parts if missing
opcam="vendor/oneplus/op5911/camera/proprietary/system_ext/priv-app/OplusCamera/OplusCamera"
opgallery="vendor/oneplus/op5911/camera/prebuilts/OnePlusGallery"

if [ ! -s "$opcam.apk" ]; then
    echo "Merging parts into $opcam.apk"
    cat "$opcam.part"* > "$opcam.apk" || { echo "Error: Failed to create $opcam.apk. Exiting build."; exit 1; }
    echo "$opcam.apk built successfully."
fi

if [ ! -s "$opgallery.apk" ]; then
    echo "Merging parts into $opgallery.apk"
    cat "$opgallery.part"* > "$opgallery.apk" || { echo "Error: Failed to create $opgallery.apk. Exiting build."; exit 1; }
    echo "$opgallery.apk built successfully."
fi
