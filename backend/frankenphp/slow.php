<?php
// GET /_oliva/slow?ms=N (phase C of the backend-slot epic, QC7): the backend contract's probe for the
// draining clause (D2). Answers 200 after N ms (at most 20 s), served by the real server, so a
// SIGTERM can arrive while a request is in flight. In the default backend's staging and dev images
// only, never prod (the image gate checks prod does not serve it); the gateway never routes
// /_oliva to the backend.
declare(strict_types=1);
$ms = max(0, min(20000, (int) ($_GET['ms'] ?? 1000)));
usleep($ms * 1000);
header('Content-Type: application/json');
echo json_encode(['slept_ms' => $ms]);
