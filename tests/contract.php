<?php

declare(strict_types=1);

use Surface\Geofencing\Geofencing;

require ($argv[1] ?? dirname(__DIR__) . '/vendor/autoload.php');
require_once dirname(__DIR__) . '/src/Geofencing.php';

function surface_native_call(string $plugin, string $op, string $payload): string
{
    if ($plugin !== 'geofencing' || $op === 'poll') {
        throw new LogicException('Unexpected route');
    }
    json_decode($payload, true, flags: JSON_THROW_ON_ERROR);
    return '{"ok":true,"value":null}';
}

Geofencing::add('office', 52.52, 13.405);
Geofencing::drain();
Geofencing::remove('office');
try {
    Geofencing::add('bad', NAN, 45);
    throw new LogicException('Invalid input accepted');
} catch (InvalidArgumentException) {
}

echo "Geofencing contract passed\n";
