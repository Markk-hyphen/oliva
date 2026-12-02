<?php
// oliva-probe (phase C of the backend-slot epic, QC7): the backend contract's probe for the trusted
// proxies clause (D1), in the default backend's staging and dev images only, never prod.
//
//   oliva-probe client-ip <peer> <x-forwarded-for>
//
// Boots the app's own kernel, so the framework applies the app's real configuration (trusted
// proxies included), then prints the client address Symfony resolves for a request from <peer>
// carrying that header. An exec, not an HTTP route: no request inside a Docker network can come
// from a public address, and a route would be attack surface. Its limit, stated in the contract:
// code in public/index.php (or a listener that changes trust per request) is not exercised.
declare(strict_types=1);

if (($argv[1] ?? '') !== 'client-ip' || !isset($argv[2], $argv[3])) {
    fwrite(STDERR, "usage: oliva-probe client-ip <peer> <x-forwarded-for>\n");
    exit(2);
}
require '/app/vendor/autoload.php';
(new Symfony\Component\Dotenv\Dotenv())->bootEnv('/app/.env');
$kernel = new App\Kernel($_SERVER['APP_ENV'] ?? 'prod', false);
$kernel->boot();
$request = Symfony\Component\HttpFoundation\Request::create('/_oliva/probe', 'GET', [], [], [], [
    'REMOTE_ADDR' => $argv[2],
    'HTTP_X_FORWARDED_FOR' => $argv[3],
]);
echo $request->getClientIp(), "\n";
