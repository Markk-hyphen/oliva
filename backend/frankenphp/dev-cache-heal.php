<?php
// Dev only (E-friction X19). Runs once per worker start, through auto_prepend_file
// (20-app.dev.ini), before Symfony boots.
//
// Symfony judges a compiled cache (container, routes) fresh by comparing each tracked file's
// mtime with the cache's in WHOLE SECONDS, and an equal second counts as fresh. A file saved
// in the same second as the compile, after it, is never seen. Here, a cache whose second
// equals a tracked file's second loses its `.meta`, which makes Symfony recompile it on this
// boot: the next compile is unambiguous unless another edit lands in that very second. A false
// positive costs one recompile, never a wrong answer. Never throws: a failure here must not
// take the app down.
(static function (): void {
    $dir = '/app/var/cache/dev';
    foreach (@glob($dir . '/*.meta') ?: [] as $meta) {
        $cache = substr($meta, 0, -5);
        $json = $meta . '.json';
        $cts = @filemtime($cache);
        if (false === $cts || !is_file($json)) {
            continue;
        }
        preg_match_all('#"(/app/[^"]+)"#', (string) @file_get_contents($json), $m);
        foreach (array_unique($m[1]) as $f) {
            $f = str_replace('\/', '/', $f);
            // vendor/ and the like live in the image and do not change in dev
            if (str_starts_with($f, '/app/vendor/')) {
                continue;
            }
            if (is_file($f) && @filemtime($f) === $cts) {
                @unlink($meta);
                @unlink($json);
                break;
            }
        }
    }
})();
