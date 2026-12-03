<?php

namespace App\Http\Controllers;

use Illuminate\Http\Request;
use Illuminate\Support\Facades\Artisan;

class ExecuteArtisanCommandController extends Controller
{
    /** @var list<string> */
    private const ALLOWED_COMMANDS = [
        'config:cache',
        'config:clear',
        'route:cache',
        'route:clear',
        'view:cache',
        'view:clear',
        'cache:clear',
        'optimize',
        'optimize:clear',
        'queue:restart',
        'migrate',
        'migrate:status',
    ];

    /**
     * Handle the incoming request.
     */
    public function __invoke(Request $request, string $name_of_command)
    {
        $normalized = str_replace(['-', '_'], ':', $name_of_command);

        if (! in_array($normalized, self::ALLOWED_COMMANDS, true)) {
            return response()->json([
                'message' => 'This Artisan command is not allowed.',
                'allowed' => self::ALLOWED_COMMANDS,
            ], 403);
        }

        Artisan::call($normalized);

        return response()->json([
            'command' => $normalized,
            'output' => Artisan::output(),
        ]);
    }
}
