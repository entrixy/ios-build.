<?php
/** Public image-only presentation settings. No account data or executable remote content. */
header('Content-Type: application/json; charset=utf-8');
header('Cache-Control: public, max-age=300');
if (($_SERVER['REQUEST_METHOD'] ?? '') !== 'GET') { http_response_code(405); echo '{"error":"method"}'; exit; }
try {
    require_once dirname(__DIR__).'/lib/app_settings.php';
    $raw = app_setting('app_presentation', '{}');
    $input = strlen($raw) <= 16384 ? json_decode($raw, true) : null;
    if (!is_array($input)) $input = [];
    $out = ['schema'=>1, 'launch'=>null, 'transition'=>null, 'valid_until'=>null];
    $host = strtolower((string)($_SERVER['HTTP_HOST'] ?? ''));
    $hosts = ['app.xn--80abi4blna6hcs.xn--p1ai','xn--80abi4blna6hcs.xn--p1ai'];
    if (!in_array($host, $hosts, true)) $host = $hosts[0];
    $until = $input['valid_until'] ?? null;
    if (is_string($until) && preg_match('/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$/D', $until)) {
        $stamp = strtotime($until);
        if ($stamp !== false && $stamp > time()) $out['valid_until'] = $until;
        else $input = [];
    }
    foreach (['launch','transition'] as $name) {
        $screen = $input[$name] ?? null;
        if (!is_array($screen)) continue;
        $v = ['background'=>'#FBE6E3'];
        if (isset($screen['background']) && is_string($screen['background']) && preg_match('/^#[0-9a-fA-F]{6}$/D', $screen['background'])) $v['background'] = $screen['background'];
        foreach (['image_url','landscape_url'] as $key) {
            $path = $screen[$key] ?? null;
            if (is_string($path) && preg_match('~^/uploads/app-splash/[a-zA-Z0-9_-]+\.(?:png|webp|jpe?g)$~D', $path)) $v[$key] = 'https://'.$host.$path;
        }
        if (isset($v['image_url'])) $out[$name] = $v;
    }
    $out['revision'] = substr(hash('sha256', json_encode($out)),0,20);
    echo json_encode($out, JSON_UNESCAPED_SLASHES|JSON_UNESCAPED_UNICODE);
} catch (Throwable $e) {
    error_log('app_presentation: '.get_class($e));
    http_response_code(503); header('Cache-Control: no-store');
    echo '{"error":"unavailable"}';
}
