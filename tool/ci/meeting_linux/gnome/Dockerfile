# GNOME Shell on Wayland, headless, with PipeWire: the desktop where the live
# control is a notification (KAP-1009). See gnome.sh.
FROM ubuntu:26.04
ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends \
    gnome-shell mutter dbus dbus-x11 pipewire pipewire-pulse wireplumber \
    pulseaudio-utils libgtk-3-0t64 libgl1-mesa-dri mesa-vulkan-drivers \
    xwayland python3 python3-numpy gsettings-desktop-schemas \
    adwaita-icon-theme fonts-dejavu-core ffmpeg libsecret-1-0 \
    libayatana-appindicator3-1 && rm -rf /var/lib/apt/lists/*
