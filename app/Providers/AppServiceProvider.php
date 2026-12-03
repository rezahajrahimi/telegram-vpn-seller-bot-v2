<?php

namespace App\Providers;
use App\Services\ImageDetectText;
use App\Services\TelegramBot;

use Illuminate\Support\ServiceProvider;

class AppServiceProvider extends ServiceProvider
{
    /**
     * Register any application services.
     */
    public function register(): void
    {
        $this->app->singleton('telegram_bot', function () {
            return new TelegramBot();
        });

        $this->app->singleton('image_detect_text', function () {
            return new ImageDetectText();
        });
    }

    /**
     * Bootstrap any application services.
     */
    public function boot(): void
    {
        //
    }
}
