FROM pgsty/silo:RELEASE.2026-11-12T00-00-00Z

COPY init-buckets.sh /usr/local/bin/streamforge-entrypoint

ENTRYPOINT ["/bin/sh", "/usr/local/bin/streamforge-entrypoint"]

CMD ["server", "/data", "--console-address", ":9001"]
