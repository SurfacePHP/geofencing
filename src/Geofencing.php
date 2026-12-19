<?php

declare(strict_types=1);

namespace Surface\Geofencing;

use InvalidArgumentException;
use Surface\Native;
use Surface\NativeRequest;

final class Geofencing
{
    private static function validate(string $id): void
    {
        if (!preg_match('/\A[a-zA-Z0-9_-]{1,64}\z/', $id)) {
            throw new InvalidArgumentException('Invalid fence ID.');
        }
    }

    public static function add(string $id, float $latitude, float $longitude, int $radius = 150): NativeRequest
    {
        self::validate($id);
        if (!is_finite($latitude) || !is_finite($longitude) || abs($latitude) > 90 || abs($longitude) > 180
            || $radius < 100 || $radius > 100000) {
            throw new InvalidArgumentException('Invalid coordinates or radius in metres.');
        }
        return Native::request('geofencing', 'add', compact('id', 'latitude', 'longitude', 'radius'));
    }

    public static function remove(string $id): NativeRequest
    {
        self::validate($id);
        return Native::request('geofencing', 'remove', compact('id'));
    }

    public static function drain(): NativeRequest
    {
        return Native::request('geofencing', 'drain');
    }
}
