#!/bin/sh
set -eu

/usr/bin/docker-entrypoint.sh "$@" &
silo_pid=$!

cleanup() {
  if kill -0 "$silo_pid" 2>/dev/null; then
    kill -TERM "$silo_pid" 2>/dev/null || true
    wait "$silo_pid" 2>/dev/null || true
  fi
}

trap cleanup EXIT
trap 'exit 143' TERM
trap 'exit 130' INT

export MC_CONFIG_DIR=/tmp/.mc

# Esperar a que Silo esté disponible
until /usr/bin/curl -fsS -o /dev/null \
  http://127.0.0.1:9000/minio/health/ready; do
  if ! kill -0 "$silo_pid" 2>/dev/null; then
    wait "$silo_pid"
  fi
  sleep 1
done

# Configurar conexión con Silo
/usr/bin/mc alias set streamforge http://127.0.0.1:9000 \
  "$MINIO_ROOT_USER" "$MINIO_ROOT_PASSWORD" >/dev/null

# Crear buckets
/usr/bin/mc mb --ignore-existing \
  streamforge/streamforge-manifests \
  streamforge/streamforge-chunks

# Activar versionado
for bucket in streamforge-manifests streamforge-chunks; do
  /usr/bin/mc version enable "streamforge/$bucket"
done

# /media es el PVC de Kubernetes; la carpeta media/video del repositorio
# permanece en el host y se carga con make upload-media-dev/pro.
VIDEO_DIR="/media/video"

# Subir archivos conservando la estructura
upload_extension() (
  for item in "$1"/*; do
    [ -e "$item" ] || continue

    if [ -d "$item" ]; then
      upload_extension "$item" "$2" "$3"

    elif [ "${item##*.}" = "$3" ]; then
      relative_path=${item#/media/}
      target="streamforge/$2/$relative_path"

      if ! /usr/bin/mc stat "$target" >/dev/null 2>&1; then
        echo "Uploading: $item -> $target"
        /usr/bin/mc cp "$item" "$target"
      else
        echo "Keeping existing object: $target"
      fi
    fi
  done
)

if [ -d "$VIDEO_DIR" ]; then
  echo "Contenido de $VIDEO_DIR:"
  ls -lah "$VIDEO_DIR"

  echo "Uploading MPD files..."
  upload_extension "$VIDEO_DIR" streamforge-manifests mpd

  echo "Uploading M4S files..."
  upload_extension "$VIDEO_DIR" streamforge-chunks m4s
else
  echo "INFO: No existe $VIDEO_DIR en el PVC; se omite la carga inicial."
  echo "Los vídeos del host se cargan con make upload-media-dev/pro."
fi

echo "Video initialization completed."

wait "$silo_pid"