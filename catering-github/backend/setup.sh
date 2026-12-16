#!/usr/bin/env bash
# =====================================================================
#  بک‌اند سامانه تجمیع و فاکتور کترینگ  —  Laravel 12 / PHP 8.4
#  اجرا:   bash setup.sh [نام-پوشه]       (پیش‌فرض: catering-backend)
#  پیش‌نیاز: php >= 8.4 ، composer ، git
# =====================================================================
set -euo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

APP_DIR="${1:-catering-backend}"
if [ ! -f artisan ]; then
  composer create-project laravel/laravel "$APP_DIR" "^12.0" --no-interaction
  cd "$APP_DIR"
fi

composer require laravel/sanctum --no-interaction
php artisan vendor:publish --provider="Laravel\Sanctum\SanctumServiceProvider" --no-interaction

mkdir -p app/Http/Controllers/Api app/Http/Middleware app/Services app/Exceptions database/migrations database/seeders

# ---------------------------------------------------------------- bootstrap
cat > bootstrap/app.php <<'PHP'
<?php

use App\Exceptions\BusinessException;
use App\Http\Middleware\RoleMiddleware;
use Illuminate\Foundation\Application;
use Illuminate\Foundation\Configuration\Exceptions;
use Illuminate\Foundation\Configuration\Middleware;
use Illuminate\Http\Request;

return Application::configure(basePath: dirname(__DIR__))
    ->withRouting(
        web: __DIR__.'/../routes/web.php',
        api: __DIR__.'/../routes/api.php',
        commands: __DIR__.'/../routes/console.php',
        health: '/up',
    )
    ->withMiddleware(function (Middleware $middleware): void {
        $middleware->alias(['role' => RoleMiddleware::class]);
    })
    ->withExceptions(function (Exceptions $exceptions): void {
        $exceptions->shouldRenderJsonWhen(fn (Request $r, Throwable $e) => $r->is('api/*') || $r->expectsJson());
        $exceptions->render(fn (BusinessException $e) => response()->json(['message' => $e->getMessage()], 422));
    })->create();
PHP

cat > app/Exceptions/BusinessException.php <<'PHP'
<?php

namespace App\Exceptions;

use RuntimeException;

class BusinessException extends RuntimeException {}
PHP

cat > app/Http/Middleware/RoleMiddleware.php <<'PHP'
<?php

namespace App\Http\Middleware;

use Closure;
use Illuminate\Http\Request;

/** admin به همه‌جا دسترسی دارد؛ بقیه فقط نقش‌های مشخص‌شده. مثال: role:operator,accounting */
class RoleMiddleware
{
    public function handle(Request $request, Closure $next, string ...$roles)
    {
        $u = $request->user();
        if (! $u || ($u->role !== 'admin' && ! in_array($u->role, $roles, true))) {
            abort(403, 'دسترسی مجاز نیست.');
        }
        return $next($request);
    }
}
PHP

# --------------------------------------------------------------- migrations
cat > database/migrations/2026_01_01_000001_create_catering_tables.php <<'PHP'
<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

return new class extends Migration
{
    public function up(): void
    {
        Schema::table('users', fn (Blueprint $t) => $t->string('role', 20)->default('operator')->after('email'));

        Schema::create('settings', function (Blueprint $t) {
            $t->string('key')->primary();
            $t->text('value')->nullable();
        });
        Schema::create('companies', function (Blueprint $t) {
            $t->id();
            $t->string('name');
            $t->string('national_id', 30)->nullable();
            $t->string('economic_code', 30)->nullable();
            $t->string('address', 500)->nullable();
            $t->decimal('profit_percent', 6, 2)->nullable();
            $t->timestamps();
        });
        Schema::create('projects', function (Blueprint $t) {
            $t->id();
            $t->string('name');
            $t->string('type', 10); // project | customs
            $t->string('location');
            $t->foreignId('company_id')->constrained();
            $t->timestamps();
        });
        Schema::create('restaurants', function (Blueprint $t) {
            $t->id();
            $t->string('name');
            $t->string('phone', 30)->nullable();
            $t->timestamps();
        });
        Schema::create('foods', function (Blueprint $t) {
            $t->id();
            $t->string('name');
            $t->unsignedBigInteger('price'); // ریال - قیمت ثابت فروش هر پرس
            $t->boolean('active')->default(true);
            $t->timestamps();
        });
        Schema::create('entries', function (Blueprint $t) {
            $t->id();
            $t->string('date', 10)->index();       // تاریخ شمسی 1405/09/11
            $t->string('period_key', 12)->index(); // 1405/09/1
            $t->foreignId('project_id')->constrained();
            $t->foreignId('restaurant_id')->constrained();
            $t->unsignedInteger('portions');
            $t->unsignedBigInteger('amount');      // جمع مبلغ خرید همان تاریخ (ریال)
            $t->timestamp('sent_at')->nullable();
            $t->unsignedBigInteger('invoice_id')->nullable()->index();
            $t->foreignId('created_by')->nullable()->constrained('users')->nullOnDelete();
            $t->timestamps();
        });
        Schema::create('invoices', function (Blueprint $t) {
            $t->id();
            $t->unsignedInteger('number')->unique();
            $t->string('date', 10);
            $t->foreignId('company_id')->constrained();
            $t->foreignId('project_id')->constrained();
            $t->string('period_key', 12);
            $t->decimal('profit_percent', 6, 2);
            $t->decimal('vat_percent', 5, 2);
            $t->unsignedBigInteger('cost_total');
            $t->unsignedBigInteger('target_total');
            $t->text('description')->nullable();
            $t->string('status', 10)->default('draft'); // draft | approved
            $t->timestamp('approved_at')->nullable();
            $t->timestamps();
        });
        Schema::create('invoice_rows', function (Blueprint $t) {
            $t->id();
            $t->foreignId('invoice_id')->constrained()->cascadeOnDelete();
            $t->unsignedBigInteger('entry_id')->nullable();
            $t->string('date', 10);
            $t->unsignedInteger('actual_portions');
            $t->unsignedBigInteger('buy_amount');
            $t->unsignedBigInteger('food_id')->nullable();
            $t->string('food_name');
            $t->unsignedBigInteger('unit_price');
            $t->unsignedInteger('sold');
            $t->timestamps();
        });
        Schema::create('payments', function (Blueprint $t) {
            $t->id();
            $t->string('kind', 3);          // in (دریافت از شرکت) | out (پرداخت به رستوران)
            $t->unsignedBigInteger('party_id');
            $t->string('date', 10);
            $t->unsignedBigInteger('amount');
            $t->string('note')->nullable();
            $t->foreignId('user_id')->nullable()->constrained()->nullOnDelete();
            $t->timestamps();
            $t->index(['kind', 'party_id']);
        });
    }

    public function down(): void
    {
        foreach (['payments', 'invoice_rows', 'invoices', 'entries', 'foods', 'restaurants', 'projects', 'companies', 'settings'] as $t) {
            Schema::dropIfExists($t);
        }
        Schema::table('users', fn (Blueprint $t) => $t->dropColumn('role'));
    }
};
PHP

# ------------------------------------------------------------------- models
cat > app/Models/User.php <<'PHP'
<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Factories\HasFactory;
use Illuminate\Foundation\Auth\User as Authenticatable;
use Illuminate\Notifications\Notifiable;
use Laravel\Sanctum\HasApiTokens;

class User extends Authenticatable
{
    use HasApiTokens, HasFactory, Notifiable;

    protected $fillable = ['name', 'email', 'password', 'role'];
    protected $hidden = ['password', 'remember_token'];

    protected function casts(): array
    {
        return ['email_verified_at' => 'datetime', 'password' => 'hashed'];
    }
}
PHP

cat > app/Models/Setting.php <<'PHP'
<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Model;

class Setting extends Model
{
    public $timestamps = false;
    public $incrementing = false;
    protected $primaryKey = 'key';
    protected $keyType = 'string';
    protected $guarded = [];

    public static function put(string $k, mixed $v): void
    {
        static::query()->updateOrInsert(['key' => $k], ['value' => (string) $v]);
    }

    public static function map(): array
    {
        return static::query()->pluck('value', 'key')->all();
    }
}
PHP

cat > app/Models/Company.php <<'PHP'
<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Model;

class Company extends Model
{
    protected $guarded = [];
    protected $casts = ['profit_percent' => 'float'];
}
PHP

cat > app/Models/Project.php <<'PHP'
<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\BelongsTo;

class Project extends Model
{
    protected $guarded = [];

    public function company(): BelongsTo { return $this->belongsTo(Company::class); }
}
PHP

cat > app/Models/Restaurant.php <<'PHP'
<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Model;

class Restaurant extends Model
{
    protected $guarded = [];
}
PHP

cat > app/Models/Food.php <<'PHP'
<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Model;

class Food extends Model
{
    protected $guarded = [];
    protected $casts = ['active' => 'boolean'];

    /** «food» در لاراول اسم غیرقابل‌شمارش است؛ جدول واقعی foods است. */
    public function getTable(): string
    {
        return 'foods';
    }
}
PHP

cat > app/Models/Entry.php <<'PHP'
<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\BelongsTo;

class Entry extends Model
{
    protected $guarded = [];
    protected $casts = ['sent_at' => 'datetime'];
    protected $appends = ['sent'];

    public function getSentAttribute(): bool { return $this->sent_at !== null; }
    public function project(): BelongsTo { return $this->belongsTo(Project::class); }
    public function restaurant(): BelongsTo { return $this->belongsTo(Restaurant::class); }
}
PHP

cat > app/Models/Invoice.php <<'PHP'
<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\BelongsTo;
use Illuminate\Database\Eloquent\Relations\HasMany;

class Invoice extends Model
{
    protected $guarded = [];
    protected $casts = ['approved_at' => 'datetime', 'profit_percent' => 'float', 'vat_percent' => 'float'];

    public function rows(): HasMany { return $this->hasMany(InvoiceRow::class)->orderBy('date')->orderBy('id'); }
    public function company(): BelongsTo { return $this->belongsTo(Company::class); }
    public function project(): BelongsTo { return $this->belongsTo(Project::class); }

    public function totals(): array
    {
        $this->loadMissing('rows');
        $sale = (int) $this->rows->sum(fn ($r) => $r->sold * $r->unit_price);
        $vat = (int) round($sale * $this->vat_percent / 100);
        return [
            'sale' => $sale,
            'vat' => $vat,
            'total' => $sale + $vat,
            'portions' => (int) $this->rows->sum('sold'),
            'deviation' => $this->target_total - $sale,      // اختلاف با هدف فروش
            'gross_profit' => $sale - $this->cost_total,
        ];
    }
}
PHP

cat > app/Models/InvoiceRow.php <<'PHP'
<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Model;

class InvoiceRow extends Model
{
    protected $guarded = [];
}
PHP

cat > app/Models/Payment.php <<'PHP'
<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Model;

class Payment extends Model
{
    protected $guarded = [];
}
PHP

# ------------------------------------------------------------------ service
cat > app/Services/InvoiceService.php <<'PHP'
<?php

namespace App\Services;

use App\Exceptions\BusinessException;
use App\Models\Entry;
use App\Models\Food;
use App\Models\Invoice;
use App\Models\InvoiceRow;
use App\Models\Project;
use App\Models\Setting;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\DB;

final class InvoiceService
{
    public static function digits(string $s): string
    {
        return strtr($s, [
            '۰' => '0', '۱' => '1', '۲' => '2', '۳' => '3', '۴' => '4', '۵' => '5', '۶' => '6', '۷' => '7', '۸' => '8', '۹' => '9',
            '٠' => '0', '١' => '1', '٢' => '2', '٣' => '3', '٤' => '4', '٥' => '5', '٦' => '6', '٧' => '7', '٨' => '8', '٩' => '9',
        ]);
    }

    /** تاریخ شمسی را به شکل 1405/09/11 برمی‌گرداند؛ نامعتبر = null */
    public static function normDate(?string $s): ?string
    {
        if (! preg_match('#^(\d{4})[/-](\d{1,2})[/-](\d{1,2})$#', trim(self::digits((string) $s)), $m)) {
            return null;
        }
        [, $y, $mo, $d] = array_map('intval', $m);
        return ($mo < 1 || $mo > 12 || $d < 1 || $d > 31) ? null : sprintf('%04d/%02d/%02d', $y, $mo, $d);
    }

    /** بازه‌های ۱۰ روزه: ۱ تا ۱۰ ، ۱۱ تا ۲۰ ، ۲۱ تا آخر ماه */
    public static function periodKey(string $date): string
    {
        [$y, $m, $d] = array_map('intval', explode('/', $date));
        return sprintf('%04d/%02d/%d', $y, $m, $d <= 10 ? 1 : ($d <= 20 ? 2 : 3));
    }

    /** هدف فروش: markup = خرید×(1+٪) ، margin = خرید÷(1−٪) */
    public function target(int $cost, float $pct, string $method): int
    {
        $p = $pct / 100;
        return (int) round($method === 'margin' && $p < 1 ? $cost / (1 - $p) : $cost * (1 + $p));
    }

    /** انتخاب تصادفی غذا برای هر ردیف (بدون تکرار پشت‌سرهم) */
    public function pickFoods(array &$rows, Collection $foods): void
    {
        $prev = null;
        foreach ($rows as &$r) {
            $c = $foods->filter(fn ($f) => $f->id !== $prev || $foods->count() === 1)->values();
            $f = $c->random();
            $r['food_id'] = $f->id;
            $r['food_name'] = $f->name;
            $r['unit_price'] = $f->price;
            $prev = $f->id;
        }
        unset($r);
    }

    /** قیمت هر پرس ثابت است؛ فقط تعداد پرس‌های فروش تغییر می‌کند تا جمع فروش به هدف نزدیک شود */
    public function allocate(array &$rows, int $target): void
    {
        $base = array_sum(array_map(fn ($r) => $r['actual_portions'] * $r['unit_price'], $rows)) ?: 1;
        $k = $target / $base;
        foreach ($rows as &$r) {
            $r['sold'] = max(1, (int) round($r['actual_portions'] * $k));
        }
        unset($r);
        for ($i = 0; $i < 5000; $i++) {
            $diff = $target - array_sum(array_map(fn ($r) => $r['sold'] * $r['unit_price'], $rows));
            $best = null;
            $bd = abs($diff);
            foreach ($rows as $i1 => $r1) {
                foreach ([1, -1] as $s1) {
                    if ($r1['sold'] + $s1 < 1) continue;
                    $d = abs($diff - $s1 * $r1['unit_price']);
                    if ($d < $bd) { $bd = $d; $best = [[$i1, $s1]]; }
                    // حرکت جفتی: یک پرس به یک ردیف اضافه و از ردیف دیگر کم شود (برای رسیدن دقیق‌تر به هدف)
                    foreach ($rows as $i2 => $r2) {
                        if ($i2 === $i1 || $r2['sold'] - $s1 < 1) continue;
                        $d = abs($diff - $s1 * $r1['unit_price'] + $s1 * $r2['unit_price']);
                        if ($d < $bd) { $bd = $d; $best = [[$i1, $s1], [$i2, -$s1]]; }
                    }
                }
            }
            if (! $best) break;
            foreach ($best as [$bi, $bs]) $rows[$bi]['sold'] += $bs;
        }
    }

    public function generate(int $projectId, string $periodKey): Invoice
    {
        return DB::transaction(function () use ($projectId, $periodKey) {
            $project = Project::with('company')->findOrFail($projectId);
            $entries = Entry::where('project_id', $projectId)->where('period_key', $periodKey)
                ->orderBy('date')->orderBy('id')->lockForUpdate()->get();

            if ($entries->isEmpty()) throw new BusinessException('برای این بازه ردیفی ثبت نشده است.');
            if ($entries->contains(fn ($e) => ! $e->sent_at)) throw new BusinessException('این بازه هنوز توسط بهره‌برداری تأیید و ارسال نشده است.');
            if ($entries->contains(fn ($e) => $e->invoice_id)) throw new BusinessException('برای این بازه قبلاً فاکتور صادر شده است.');

            $foods = Food::where('active', true)->get();
            if ($foods->isEmpty()) throw new BusinessException('منوی غذا خالی است.');

            $s = Setting::map();
            $pct = (float) ($project->company->profit_percent ?: ($s['profit_percent'] ?? 20));
            $cost = (int) $entries->sum('amount');
            $target = $this->target($cost, $pct, $s['profit_method'] ?? 'markup');

            $rows = $entries->map(fn ($e) => [
                'entry_id' => $e->id, 'date' => $e->date, 'actual_portions' => $e->portions, 'buy_amount' => $e->amount,
            ])->all();
            $this->pickFoods($rows, $foods);
            $this->allocate($rows, $target);

            $number = (Invoice::max('number') ?? ((int) ($s['invoice_start'] ?? 201) - 1)) + 1;
            $invoice = Invoice::create([
                'number' => $number,
                'date' => $entries->last()->date,
                'company_id' => $project->company_id,
                'project_id' => $project->id,
                'period_key' => $periodKey,
                'profit_percent' => $pct,
                'vat_percent' => (float) ($s['vat_percent'] ?? 10),
                'cost_total' => $cost,
                'target_total' => $target,
                'description' => "تهیه غذای پرسنل {$project->name} از تاریخ {$entries->first()->date} لغایت {$entries->last()->date} به شرح پیوست می‌باشد (هزینه‌های سرویس، مخلفات و ارسال در مبلغ فاکتور لحاظ گردیده است)",
            ]);
            foreach ($rows as $r) {
                InvoiceRow::create($r + ['invoice_id' => $invoice->id]);
            }
            Entry::whereIn('id', $entries->pluck('id'))->update(['invoice_id' => $invoice->id]);
            return $invoice;
        });
    }
}
PHP

# -------------------------------------------------------------- controllers
cat > app/Http/Controllers/Api/AuthController.php <<'PHP'
<?php

namespace App\Http\Controllers\Api;

use App\Http\Controllers\Controller;
use App\Models\User;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\Hash;

class AuthController extends Controller
{
    /** نام کاربری همان ستون email است و می‌تواند هر متنی (مثلاً admin) باشد. */
    public function login(Request $r)
    {
        $d = $r->validate(['email' => 'required|string|max:255', 'password' => 'required|string']);
        $u = User::where('email', trim($d['email']))->first();
        if (! $u || ! Hash::check($d['password'], $u->password)) {
            return response()->json(['message' => 'نام کاربری یا رمز عبور نادرست است.'], 401);
        }
        return ['token' => $u->createToken('web')->plainTextToken, 'user' => $u->only('id', 'name', 'email', 'role')];
    }

    public function me(Request $r) { return $r->user()->only('id', 'name', 'email', 'role'); }

    /** تغییر نام کاربری و/یا رمز عبور توسط خود کاربر (با تأیید رمز فعلی) */
    public function credentials(Request $r)
    {
        $u = $r->user();
        $d = $r->validate([
            'current_password' => 'required|string',
            'username' => 'nullable|string|min:3|max:255|unique:users,email,'.$u->id,
            'password' => 'nullable|string|min:8|confirmed',
        ]);
        if (! Hash::check($d['current_password'], $u->password)) {
            return response()->json(['message' => 'رمز عبور فعلی نادرست است.', 'errors' => ['current_password' => ['رمز عبور فعلی نادرست است.']]], 422);
        }
        $username = trim((string) ($d['username'] ?? ''));
        if ($username === '' && empty($d['password'])) {
            return response()->json(['message' => 'تغییری ارسال نشده است.'], 422);
        }
        if ($username !== '') { $u->email = $username; }
        if (! empty($d['password'])) {
            $u->password = $d['password'];
            $cur = $u->currentAccessToken()?->id;
            $u->tokens()->when($cur, fn ($q) => $q->where('id', '!=', $cur))->delete();
        }
        $u->save();
        return $u->only('id', 'name', 'email', 'role');
    }

    public function logout(Request $r)
    {
        $r->user()->currentAccessToken()->delete();
        return ['ok' => true];
    }
}
PHP

cat > app/Http/Controllers/Api/MasterController.php <<'PHP'
<?php

namespace App\Http\Controllers\Api;

use App\Http\Controllers\Controller;
use App\Models\Company;
use App\Models\Food;
use App\Models\Project;
use App\Models\Restaurant;
use Illuminate\Database\QueryException;
use Illuminate\Http\Request;

/** CRUD عمومی: companies | projects | restaurants | foods */
class MasterController extends Controller
{
    private function cfg(string $res): array
    {
        return [
            'companies' => [Company::class, [
                'name' => 'required|string|max:255', 'national_id' => 'nullable|string|max:30',
                'economic_code' => 'nullable|string|max:30', 'address' => 'nullable|string|max:500',
                'profit_percent' => 'nullable|numeric|min:0|max:900',
            ], []],
            'projects' => [Project::class, [
                'name' => 'required|string|max:255', 'type' => 'required|in:project,customs',
                'location' => 'required|string|max:255', 'company_id' => 'required|exists:companies,id',
            ], ['company']],
            'restaurants' => [Restaurant::class, ['name' => 'required|string|max:255', 'phone' => 'nullable|string|max:30'], []],
            'foods' => [Food::class, ['name' => 'required|string|max:255', 'price' => 'required|integer|min:1', 'active' => 'boolean'], []],
        ][$res];
    }

    public function index(string $res)
    {
        [$model, , $with] = $this->cfg($res);
        return $model::with($with)->orderBy('id')->get();
    }

    public function store(Request $r, string $res)
    {
        [$model, $rules, $with] = $this->cfg($res);
        return response()->json($model::create($r->validate($rules))->load($with), 201);
    }

    public function update(Request $r, string $res, int $id)
    {
        [$model, $rules, $with] = $this->cfg($res);
        $row = $model::findOrFail($id);
        $row->update($r->validate($rules));
        return $row->load($with);
    }

    public function destroy(string $res, int $id)
    {
        [$model] = $this->cfg($res);
        try {
            $model::findOrFail($id)->delete();
        } catch (QueryException) {
            return response()->json(['message' => 'این مورد در سوابق استفاده شده و قابل حذف نیست.'], 409);
        }
        return ['ok' => true];
    }

    /** فهرست‌های لازم برای فرم‌ها (همه نقش‌ها) */
    public function lookups()
    {
        return [
            'projects' => Project::with('company')->orderBy('name')->get(),
            'restaurants' => Restaurant::orderBy('name')->get(),
            'foods' => Food::where('active', true)->orderBy('name')->get(),
        ];
    }
}
PHP

cat > app/Http/Controllers/Api/SettingController.php <<'PHP'
<?php

namespace App\Http\Controllers\Api;

use App\Http\Controllers\Controller;
use App\Models\Setting;
use Illuminate\Http\Request;

class SettingController extends Controller
{
    public function show() { return Setting::map(); }

    public function update(Request $r)
    {
        $d = $r->validate([
            'profit_percent' => 'sometimes|numeric|min:0|max:900',
            'profit_method' => 'sometimes|in:markup,margin',
            'vat_percent' => 'sometimes|numeric|min:0|max:100',
            'invoice_start' => 'sometimes|integer|min:1',
            'seller_name' => 'sometimes|nullable|string|max:255',
            'seller_national_id' => 'sometimes|nullable|string|max:30',
            'seller_economic_code' => 'sometimes|nullable|string|max:30',
            'seller_address' => 'sometimes|nullable|string|max:500',
        ]);
        foreach ($d as $k => $v) Setting::put($k, $v ?? '');
        return Setting::map();
    }
}
PHP

cat > app/Http/Controllers/Api/UserController.php <<'PHP'
<?php

namespace App\Http\Controllers\Api;

use App\Http\Controllers\Controller;
use App\Models\User;
use Illuminate\Http\Request;

class UserController extends Controller
{
    public function index() { return User::orderBy('id')->get(['id', 'name', 'email', 'role']); }

    public function store(Request $r)
    {
        $d = $r->validate([
            'name' => 'required|string|max:255', 'email' => 'required|string|min:3|max:255|unique:users',
            'password' => 'required|string|min:8', 'role' => 'required|in:admin,accounting,operator',
        ]);
        return response()->json(User::create($d)->only('id', 'name', 'email', 'role'), 201);
    }

    /** مدیر: تغییر نام، نام کاربری، نقش یا رمز هر کاربر */
    public function update(Request $r, User $user)
    {
        $d = $r->validate([
            'name' => 'sometimes|required|string|max:255',
            'email' => 'sometimes|required|string|min:3|max:255|unique:users,email,'.$user->id,
            'password' => 'nullable|string|min:8',
            'role' => 'sometimes|required|in:admin,accounting,operator',
        ]);
        if (isset($d['role']) && $d['role'] !== 'admin' && $user->id === $r->user()->id) {
            return response()->json(['message' => 'نقش مدیر حساب خودتان را نمی‌توانید تغییر دهید.'], 422);
        }
        if (empty($d['password'])) { unset($d['password']); }
        $user->update($d);
        if (isset($d['password'])) {
            $cur = $user->id === $r->user()->id ? $r->user()->currentAccessToken()?->id : null;
            $user->tokens()->when($cur, fn ($q) => $q->where('id', '!=', $cur))->delete();
        }
        return $user->only('id', 'name', 'email', 'role');
    }

    public function destroy(Request $r, User $user)
    {
        if ($user->id === $r->user()->id) return response()->json(['message' => 'حذف حساب خودتان ممکن نیست.'], 422);
        $user->delete();
        return ['ok' => true];
    }
}
PHP

cat > app/Http/Controllers/Api/EntryController.php <<'PHP'
<?php

namespace App\Http\Controllers\Api;

use App\Exceptions\BusinessException;
use App\Http\Controllers\Controller;
use App\Models\Entry;
use App\Services\InvoiceService as S;
use Illuminate\Http\Request;
use Illuminate\Validation\ValidationException;

/** پنل بهره‌برداری: ثبت روزانه تعداد غذا و مبلغ */
class EntryController extends Controller
{
    private function data(Request $r): array
    {
        $d = $r->validate([
            'date' => 'required|string', 'project_id' => 'required|exists:projects,id',
            'restaurant_id' => 'required|exists:restaurants,id',
            'portions' => 'required|integer|min:1', 'amount' => 'required|integer|min:1',
        ]);
        $date = S::normDate($d['date']) ?? throw ValidationException::withMessages(['date' => 'تاریخ شمسی معتبر نیست.']);
        return array_merge($d, ['date' => $date, 'period_key' => S::periodKey($date)]);
    }

    private function guardBatch(array $d): void
    {
        if (Entry::where('project_id', $d['project_id'])->where('period_key', $d['period_key'])->whereNotNull('invoice_id')->exists()) {
            throw new BusinessException('برای این بازه قبلاً فاکتور صادر شده است.');
        }
    }

    public function index(Request $r)
    {
        return Entry::with('project.company', 'restaurant')
            ->when($r->query('project_id'), fn ($q, $v) => $q->where('project_id', $v))
            ->when($r->query('period_key'), fn ($q, $v) => $q->where('period_key', $v))
            ->orderByDesc('date')->orderByDesc('id')->get();
    }

    public function store(Request $r)
    {
        $d = $this->data($r);
        $this->guardBatch($d);
        return response()->json(Entry::create($d + ['created_by' => $r->user()->id])->load('project', 'restaurant'), 201);
    }

    public function update(Request $r, Entry $entry)
    {
        if ($entry->sent_at) throw new BusinessException('این ردیف تأیید و قفل شده است.');
        $d = $this->data($r);
        $this->guardBatch($d);
        $entry->update($d);
        return $entry->load('project', 'restaurant');
    }

    public function destroy(Entry $entry)
    {
        if ($entry->sent_at) throw new BusinessException('این ردیف تأیید و قفل شده است.');
        $entry->delete();
        return ['ok' => true];
    }
}
PHP

cat > app/Http/Controllers/Api/BatchController.php <<'PHP'
<?php

namespace App\Http\Controllers\Api;

use App\Exceptions\BusinessException;
use App\Http\Controllers\Controller;
use App\Models\Entry;
use Illuminate\Http\Request;

/** بازه‌های ۱۰ روزه (تجمیع ردیف‌های هر پروژه) */
class BatchController extends Controller
{
    public static function build()
    {
        return Entry::with('project.company', 'restaurant')->orderBy('date')->get()
            ->groupBy(fn ($e) => $e->project_id.'|'.$e->period_key)
            ->map(fn ($g) => [
                'key' => $g->first()->project_id.'|'.$g->first()->period_key,
                'project_id' => $g->first()->project_id,
                'project' => $g->first()->project,
                'period_key' => $g->first()->period_key,
                'portions' => (int) $g->sum('portions'),
                'amount' => (int) $g->sum('amount'),
                'sent' => $g->every(fn ($e) => $e->sent),
                'invoice_id' => $g->pluck('invoice_id')->filter()->first(),
                'entries' => $g->values(),
            ])
            ->sortByDesc(fn ($b) => $b['entries'][0]->date)->values();
    }

    /** ?sent=1&invoiced=0 */
    public function index(Request $r)
    {
        return self::build()
            ->when($r->has('sent'), fn ($c) => $c->filter(fn ($b) => $b['sent'] === $r->boolean('sent')))
            ->when($r->has('invoiced'), fn ($c) => $c->filter(fn ($b) => ($b['invoice_id'] !== null) === $r->boolean('invoiced')))
            ->values();
    }

    private function scope(Request $r)
    {
        $d = $r->validate(['project_id' => 'required|exists:projects,id', 'period_key' => ['required', 'regex:#^\d{4}/\d{2}/[123]$#']]);
        return Entry::where('project_id', $d['project_id'])->where('period_key', $d['period_key']);
    }

    /** تأیید بهره‌برداری و ارسال به حسابداری */
    public function send(Request $r)
    {
        $q = $this->scope($r);
        if (! $q->exists()) throw new BusinessException('ردیفی برای این بازه نیست.');
        $q->whereNull('sent_at')->update(['sent_at' => now()]);
        return ['ok' => true];
    }

    /** بازگشت به بهره‌برداری (فقط قبل از صدور فاکتور) */
    public function unsend(Request $r)
    {
        $q = $this->scope($r);
        if ((clone $q)->whereNotNull('invoice_id')->exists()) throw new BusinessException('برای این بازه فاکتور صادر شده است.');
        $q->update(['sent_at' => null]);
        return ['ok' => true];
    }
}
PHP

cat > app/Http/Controllers/Api/InvoiceController.php <<'PHP'
<?php

namespace App\Http\Controllers\Api;

use App\Exceptions\BusinessException;
use App\Http\Controllers\Controller;
use App\Models\Entry;
use App\Models\Food;
use App\Models\Invoice;
use App\Models\InvoiceRow;
use App\Services\InvoiceService as S;
use Illuminate\Http\Request;
use Illuminate\Support\Arr;
use Illuminate\Support\Facades\DB;
use Illuminate\Validation\ValidationException;

class InvoiceController extends Controller
{
    public function __construct(private S $svc) {}

    private function present(Invoice $i): array
    {
        $i->load('company', 'project', 'rows');
        return $i->toArray() + ['totals' => $i->totals()];
    }

    private function draft(Invoice $i): Invoice
    {
        if ($i->status !== 'draft') throw new BusinessException('فاکتور تأیید شده است؛ ابتدا آن را بازگشایی کنید.');
        return $i;
    }

    public function index()
    {
        return Invoice::with('company', 'project', 'rows')->orderByDesc('number')->get()
            ->map(fn ($i) => $i->toArray() + ['totals' => $i->totals()]);
    }

    public function show(Invoice $invoice) { return $this->present($invoice); }

    public function generate(Request $r)
    {
        $d = $r->validate(['project_id' => 'required|exists:projects,id', 'period_key' => ['required', 'regex:#^\d{4}/\d{2}/[123]$#']]);
        return response()->json($this->present($this->svc->generate($d['project_id'], $d['period_key'])), 201);
    }

    /** ویرایش پیش‌نویس: تاریخ، توضیحات، نوع غذا و تعداد فروش هر ردیف */
    public function update(Request $r, Invoice $invoice)
    {
        $this->draft($invoice);
        $d = $r->validate([
            'date' => 'sometimes|string', 'description' => 'sometimes|nullable|string|max:2000',
            'rows' => 'sometimes|array', 'rows.*.id' => 'required|integer',
            'rows.*.sold' => 'sometimes|integer|min:1', 'rows.*.food_id' => 'sometimes|exists:foods,id',
        ]);
        DB::transaction(function () use ($d, $invoice) {
            if (isset($d['date'])) {
                $invoice->date = S::normDate($d['date']) ?? throw ValidationException::withMessages(['date' => 'تاریخ شمسی معتبر نیست.']);
            }
            if (array_key_exists('description', $d)) $invoice->description = $d['description'];
            $invoice->save();
            foreach ($d['rows'] ?? [] as $x) {
                $row = InvoiceRow::where('invoice_id', $invoice->id)->findOrFail($x['id']);
                if (isset($x['food_id'])) {
                    $f = Food::findOrFail($x['food_id']);
                    $row->fill(['food_id' => $f->id, 'food_name' => $f->name, 'unit_price' => $f->price]);
                }
                if (isset($x['sold'])) $row->sold = $x['sold'];
                $row->save();
            }
        });
        return $this->present($invoice->refresh());
    }

    private function rowsArray(Invoice $i): array
    {
        return $i->rows->map(fn ($r) => $r->only('id', 'actual_portions', 'food_id', 'food_name', 'unit_price', 'sold'))->all();
    }

    private function saveRows(array $rows): void
    {
        foreach ($rows as $r) {
            InvoiceRow::whereKey($r['id'])->update(Arr::only($r, ['food_id', 'food_name', 'unit_price', 'sold']));
        }
    }

    /** انتخاب مجدد تصادفی غذاها + محاسبه مجدد تعداد */
    public function reshuffle(Invoice $invoice)
    {
        $this->draft($invoice)->load('rows');
        $foods = Food::where('active', true)->get();
        if ($foods->isEmpty()) throw new BusinessException('منوی غذا خالی است.');
        $rows = $this->rowsArray($invoice);
        $this->svc->pickFoods($rows, $foods);
        $this->svc->allocate($rows, $invoice->target_total);
        $this->saveRows($rows);
        return $this->present($invoice->refresh());
    }

    /** فقط محاسبه مجدد تعداد پرس‌ها با غذاهای فعلی */
    public function rebalance(Invoice $invoice)
    {
        $this->draft($invoice)->load('rows');
        $rows = $this->rowsArray($invoice);
        $this->svc->allocate($rows, $invoice->target_total);
        $this->saveRows($rows);
        return $this->present($invoice->refresh());
    }

    public function approve(Invoice $invoice)
    {
        $this->draft($invoice)->update(['status' => 'approved', 'approved_at' => now()]);
        return $this->present($invoice);
    }

    public function reopen(Invoice $invoice)
    {
        if ($invoice->status !== 'approved') throw new BusinessException('فاکتور در حالت پیش‌نویس است.');
        $invoice->update(['status' => 'draft', 'approved_at' => null]);
        return $this->present($invoice);
    }

    /** حذف پیش‌نویس؛ بازه دوباره به حالت «منتظر فاکتور» برمی‌گردد */
    public function destroy(Invoice $invoice)
    {
        $this->draft($invoice);
        DB::transaction(function () use ($invoice) {
            Entry::where('invoice_id', $invoice->id)->update(['invoice_id' => null]);
            $invoice->delete();
        });
        return ['ok' => true];
    }
}
PHP

cat > app/Http/Controllers/Api/PaymentController.php <<'PHP'
<?php

namespace App\Http\Controllers\Api;

use App\Http\Controllers\Controller;
use App\Models\Company;
use App\Models\Payment;
use App\Models\Restaurant;
use App\Services\InvoiceService as S;
use Illuminate\Http\Request;
use Illuminate\Validation\ValidationException;

/** kind=in : دریافت از شرکت (party_id = company) ، kind=out : پرداخت به رستوران (party_id = restaurant) */
class PaymentController extends Controller
{
    public function index(Request $r)
    {
        return Payment::when($r->query('kind'), fn ($q, $v) => $q->where('kind', $v))
            ->when($r->query('party_id'), fn ($q, $v) => $q->where('party_id', $v))
            ->orderByDesc('date')->orderByDesc('id')->get();
    }

    public function store(Request $r)
    {
        $d = $r->validate([
            'kind' => 'required|in:in,out', 'party_id' => 'required|integer', 'date' => 'required|string',
            'amount' => 'required|integer|min:1', 'note' => 'nullable|string|max:255',
        ]);
        $exists = $d['kind'] === 'in' ? Company::whereKey($d['party_id'])->exists() : Restaurant::whereKey($d['party_id'])->exists();
        if (! $exists) throw ValidationException::withMessages(['party_id' => 'طرف حساب پیدا نشد.']);
        $d['date'] = S::normDate($d['date']) ?? throw ValidationException::withMessages(['date' => 'تاریخ شمسی معتبر نیست.']);
        return response()->json(Payment::create($d + ['user_id' => $r->user()->id]), 201);
    }

    public function destroy(Payment $payment)
    {
        $payment->delete();
        return ['ok' => true];
    }
}
PHP

cat > app/Http/Controllers/Api/ReportController.php <<'PHP'
<?php

namespace App\Http\Controllers\Api;

use App\Http\Controllers\Controller;
use App\Models\Company;
use App\Models\Entry;
use App\Models\Invoice;
use App\Models\Payment;
use App\Models\Restaurant;
use Illuminate\Http\Request;

class ReportController extends Controller
{
    private function build(): array
    {
        $inv = Invoice::where('status', 'approved')->with('rows')->get()
            ->groupBy('company_id')->map(fn ($g) => $g->sum(fn ($i) => $i->totals()['total']));
        $in = Payment::where('kind', 'in')->selectRaw('party_id, sum(amount) as s')->groupBy('party_id')->pluck('s', 'party_id');
        $out = Payment::where('kind', 'out')->selectRaw('party_id, sum(amount) as s')->groupBy('party_id')->pluck('s', 'party_id');
        $buy = Entry::whereNotNull('sent_at')->selectRaw('restaurant_id, sum(amount) as s')->groupBy('restaurant_id')->pluck('s', 'restaurant_id');

        $row = fn ($x, $due, $paid) => ['id' => $x->id, 'name' => $x->name, 'due' => (int) $due, 'paid' => (int) $paid, 'balance' => (int) $due - (int) $paid];
        return [
            'receivable' => Company::orderBy('id')->get()->map(fn ($c) => $row($c, $inv[$c->id] ?? 0, $in[$c->id] ?? 0))->all(),
            'payable' => Restaurant::orderBy('id')->get()->map(fn ($x) => $row($x, $buy[$x->id] ?? 0, $out[$x->id] ?? 0))->all(),
        ];
    }

    /** حساب‌های دریافتنی (شرکت‌ها) و پرداختنی (رستوران‌ها) */
    public function parties() { return $this->build(); }

    /** داشبورد مدیریتی */
    public function dashboard()
    {
        $p = $this->build();
        $approved = Invoice::where('status', 'approved')->with('rows')->get();
        $sale = $approved->sum(fn ($i) => $i->totals()['sale']);
        $cost = $approved->sum('cost_total');
        $pending = fn ($q) => $q->select('project_id', 'period_key')->distinct()->get()->count();
        return [
            'receivable_total' => array_sum(array_column($p['receivable'], 'balance')),
            'payable_total' => array_sum(array_column($p['payable'], 'balance')),
            'sales_excl_vat' => (int) $sale,
            'cost' => (int) $cost,
            'gross_profit' => (int) ($sale - $cost),
            'sold_portions' => (int) $approved->sum(fn ($i) => $i->totals()['portions']),
            'batches_waiting_operator' => $pending(Entry::whereNull('sent_at')),
            'batches_waiting_invoice' => $pending(Entry::whereNotNull('sent_at')->whereNull('invoice_id')),
            'draft_invoices' => Invoice::where('status', 'draft')->count(),
            'receivable' => $p['receivable'],
            'payable' => $p['payable'],
        ];
    }

    /** صورت‌حساب یک طرف: ?type=c|r&id= */
    public function ledger(Request $r)
    {
        $d = $r->validate(['type' => 'required|in:c,r', 'id' => 'required|integer']);
        $ev = collect();
        if ($d['type'] === 'c') {
            Invoice::where('status', 'approved')->where('company_id', $d['id'])->with('rows')->get()
                ->each(fn ($i) => $ev->push(['date' => $i->date, 'text' => 'فاکتور شماره '.$i->number, 'debit' => $i->totals()['total'], 'credit' => 0]));
            Payment::where('kind', 'in')->where('party_id', $d['id'])->get()
                ->each(fn ($p) => $ev->push(['date' => $p->date, 'text' => 'دریافت '.$p->note, 'debit' => 0, 'credit' => $p->amount]));
        } else {
            Entry::with('project')->whereNotNull('sent_at')->where('restaurant_id', $d['id'])->get()
                ->each(fn ($e) => $ev->push(['date' => $e->date, 'text' => "خرید {$e->portions} پرس ({$e->project->name})", 'debit' => $e->amount, 'credit' => 0]));
            Payment::where('kind', 'out')->where('party_id', $d['id'])->get()
                ->each(fn ($p) => $ev->push(['date' => $p->date, 'text' => 'پرداخت '.$p->note, 'debit' => 0, 'credit' => $p->amount]));
        }
        $bal = 0;
        return $ev->sortBy('date')->values()->map(function ($e) use (&$bal) {
            $bal += $e['debit'] - $e['credit'];
            return $e + ['balance' => $bal];
        });
    }
}
PHP

cat > app/Http/Controllers/Api/ImportExportController.php <<'PHP'
<?php

namespace App\Http\Controllers\Api;

use App\Http\Controllers\Controller;
use App\Models\Setting;
use App\Services\InvoiceService as S;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Str;

/**
 * ورود و خروجی اطلاعات با API (JSON / CSV).
 * داده‌ها همان بلوک «catering_db» هستند که رابط کاربری نیز با آن کار می‌کند.
 */
class ImportExportController extends Controller
{
    /** هر منبع را کدام نقش‌ها (غیر از admin) می‌توانند بخوانند */
    private const READ = [
        'entries' => ['operator', 'accounting'], 'payments' => ['accounting'], 'invoices' => ['accounting'],
        'companies' => [], 'projects' => [], 'restaurants' => [], 'foods' => [],
    ];

    /** هر منبع را کدام نقش‌ها (غیر از admin) می‌توانند وارد کنند */
    private const WRITE = [
        'entries' => ['operator'], 'payments' => ['accounting'],
        'companies' => [], 'projects' => [], 'restaurants' => [], 'foods' => [],
    ];

    private function allow(Request $r, string $res, array $map): void
    {
        abort_unless(array_key_exists($res, $map), 404, 'منبع نامعتبر است.');
        $role = $r->user()->role;
        abort_unless($role === 'admin' || in_array($role, $map[$res], true), 403, 'دسترسی به این بخش مجاز نیست.');
    }

    private static function key(?string $s): string
    {
        $s = strtr(trim((string) $s), ['ي' => 'ی', 'ك' => 'ک']);
        return S::digits((string) preg_replace('/[\s\x{200c}]+/u', ' ', $s));
    }

    private static function find(array $list, mixed $name): ?array
    {
        $k = self::key((string) $name);
        foreach ($list as $x) {
            if (self::key($x['name'] ?? '') === $k) {
                return $x;
            }
        }
        return null;
    }

    private static function int(mixed $v): int
    {
        return (int) round((float) preg_replace('/[^0-9.]/', '', S::digits((string) $v)));
    }

    /** درصد: '' = خالی ، false = نامعتبر ، وگرنه عدد */
    private static function pct(mixed $v): float|string|false
    {
        $s = S::digits(str_replace(['٫', '%', '٪', ' '], ['.', '', '', ''], (string) $v));
        if ($s === '') {
            return '';
        }
        return (! is_numeric($s) || $s < 0 || $s > 900) ? false : (float) $s;
    }

    private static function meal(mixed $v): ?string
    {
        $t = trim((string) $v);
        return in_array($t, ['lunch', 'ناهار'], true) ? 'lunch' : (in_array($t, ['dinner', 'شام'], true) ? 'dinner' : null);
    }

    private static function per(string $date): string
    {
        [$y, $m, $d] = array_map('intval', explode('/', $date));
        return $y.'/'.$m.'/'.($d <= 10 ? 1 : ($d <= 20 ? 2 : 3));
    }

    public function export(Request $r, string $res)
    {
        $this->allow($r, $res, self::READ);
        $raw = Setting::map()['catering_db'] ?? null;
        abort_if(! $raw, 409, 'هنوز داده‌ای ثبت نشده است؛ یک‌بار با حساب مدیر وارد برنامه شوید.');
        $d = json_decode($raw, true);
        $nm = fn (string $list, $id) => collect($d[$list] ?? [])->firstWhere('id', $id)['name'] ?? '';

        $rows = collect(match ($res) {
            'entries' => collect($d['entries'] ?? [])->map(fn ($e) => [
                'date' => $e['date'], 'meal' => ($e['meal'] ?? 'dinner') === 'lunch' ? 'lunch' : 'dinner',
                'project' => $nm('projects', $e['projectId'] ?? null), 'restaurant' => $nm('restaurants', $e['restId'] ?? null),
                'staff' => $e['staff'] ?? null, 'customs' => $e['customs'] ?? null, 'misc' => $e['misc'] ?? null, 'misc_names' => $e['miscNames'] ?? '',
                'count' => (int) $e['count'], 'rate' => $e['rate'] ?? null, 'amount' => (int) $e['amount'],
                'status' => ! empty($e['invId']) ? 'invoiced' : (! empty($e['sent']) ? 'sent' : 'draft'),
            ])->all(),
            'companies' => collect($d['companies'] ?? [])->map(fn ($c) => [
                'name' => $c['name'], 'national_id' => $c['nid'] ?? '', 'economic_code' => $c['econ'] ?? '',
                'address' => $c['addr'] ?? '', 'profit_percent' => ($c['profit'] ?? '') === '' ? null : (float) $c['profit'],
            ])->all(),
            'projects' => collect($d['projects'] ?? [])->map(fn ($p) => [
                'name' => $p['name'], 'type' => $p['type'] ?? '', 'location' => $p['loc'] ?? '',
                'company' => $nm('companies', $p['companyId'] ?? null), 'profit_percent' => ($p['profit'] ?? '') === '' ? null : (float) $p['profit'],
            ])->all(),
            'restaurants' => collect($d['restaurants'] ?? [])->map(fn ($x) => ['name' => $x['name'], 'phone' => $x['phone'] ?? ''])->all(),
            'foods' => collect($d['foods'] ?? [])->map(fn ($x) => ['name' => $x['name'], 'price' => (int) $x['price'], 'code' => $x['code'] ?? ''])->all(),
            'payments' => collect($d['payments'] ?? [])->map(fn ($p) => [
                'date' => $p['date'], 'kind' => $p['kind'], 'party' => $nm($p['kind'] === 'in' ? 'companies' : 'restaurants', $p['pid'] ?? null),
                'amount' => (int) $p['amount'], 'note' => $p['note'] ?? '',
            ])->all(),
            'invoices' => collect($d['invoices'] ?? [])->map(function ($i) use ($d, $nm) {
                $sale = (int) collect($i['rows'] ?? [])->sum(fn ($x) => $x['qty'] * $x['price']);
                $vat = (int) round($sale * ($d['s']['vat'] ?? 10) / 100);
                return [
                    'number' => $i['no'] ?? null, 'date' => $i['date'] ?? null, 'meal' => ($i['meal'] ?? '') ?: null, 'company' => $nm('companies', $i['companyId'] ?? null),
                    'project' => $nm('projects', $i['projectId'] ?? null), 'period' => $i['pk'] ?? null, 'profit_percent' => $i['pct'] ?? null,
                    'cost_total' => (int) ($i['cost'] ?? 0), 'target_total' => (int) round($i['T'] ?? 0),
                    'sale' => $sale, 'vat' => $vat, 'total' => $sale + $vat, 'status' => $i['status'] ?? null,
                ];
            })->all(),
        });

        if ($r->query('format') === 'csv') {
            $f = fopen('php://temp', 'r+');
            if ($rows->isNotEmpty()) {
                fputcsv($f, array_keys($rows->first()), ',', '"', '');
                foreach ($rows as $row) {
                    fputcsv($f, array_values($row), ',', '"', '');
                }
            }
            rewind($f);
            $csv = "\xEF\xBB\xBF".stream_get_contents($f);
            fclose($f);
            return response($csv, 200, ['Content-Type' => 'text/csv; charset=UTF-8', 'Content-Disposition' => 'attachment; filename="'.$res.'.csv"']);
        }
        return ['count' => $rows->count(), 'data' => $rows->values()];
    }

    public function import(Request $r, string $res)
    {
        $this->allow($r, $res, self::WRITE);
        $in = $r->validate(['rows' => 'required|array|min:1|max:5000', 'rows.*' => 'array', 'dry_run' => 'sometimes|boolean']);
        $dry = $r->boolean('dry_run');

        return DB::transaction(function () use ($res, $in, $dry) {
            $row = DB::table('settings')->where('key', 'catering_db')->lockForUpdate()->first();
            abort_if(! $row, 409, 'هنوز داده‌ای ثبت نشده است؛ یک‌بار با حساب مدیر وارد برنامه شوید.');
            $d = json_decode($row->value, true);
            [$added, $updated, $errors] = $this->apply($res, $d, $in['rows']);
            if (! $dry && ($added || $updated)) {
                Setting::put('catering_db', json_encode($d, JSON_UNESCAPED_UNICODE | JSON_THROW_ON_ERROR));
            }
            return ['dry_run' => $dry, 'added' => $added, 'updated' => $updated, 'errors' => $errors];
        });
    }

    /** @return array{0:int,1:int,2:array} */
    private function apply(string $res, array &$d, array $rows): array
    {
        $added = 0;
        $updated = 0;
        $errors = [];
        $id = fn () => strtolower(Str::random(7));

        foreach (array_values($rows) as $i => $x) {
            $fail = function (string $m) use (&$errors, $i) {
                $errors[] = ['row' => $i + 1, 'message' => $m];
            };
            $name = trim((string) ($x['name'] ?? ''));

            switch ($res) {
                case 'entries':
                    $date = S::normDate((string) ($x['date'] ?? ''));
                    if (! $date) { $fail('تاریخ شمسی معتبر نیست.'); break; }
                    $meal = self::meal($x['meal'] ?? '');
                    if (! $meal) { $fail('meal باید lunch (ناهار) یا dinner (شام) باشد.'); break; }
                    $pj = self::find($d['projects'] ?? [], $x['project'] ?? '');
                    if (! $pj) { $fail('پروژه پیدا نشد.'); break; }
                    $rs = self::find($d['restaurants'] ?? [], $x['restaurant'] ?? '');
                    if (! $rs) { $fail('رستوران پیدا نشد.'); break; }
                    $st = self::int($x['staff'] ?? 0);
                    $cu = self::int($x['customs'] ?? 0);
                    $mi = self::int($x['misc'] ?? 0);
                    $c = $st + $cu + $mi;
                    if ($c < 1) { $c = self::int($x['count'] ?? 0); $st = $c; }
                    if ($c < 1) { $fail('تعداد پرسنل معتبر نیست.'); break; }
                    $a = self::int($x['amount'] ?? 0);
                    $rt = self::int($x['rate'] ?? 0);
                    if ($a < 1 && $rt > 0) { $a = $c * $rt; }
                    if ($a < 1) { $fail('مبلغ یا نرخ معتبر نیست.'); break; }
                    if ($rt < 1) { $rt = (int) round($a / $c); }
                    $k = $pj['id'].'|'.self::per($date).'|'.$meal;
                    $locked = collect($d['entries'] ?? [])->contains(
                        fn ($e) => ! empty($e['invId']) && ($e['projectId'] ?? '').'|'.self::per($e['date']).'|'.(($e['meal'] ?? 'dinner') === 'lunch' ? 'lunch' : 'dinner') === $k
                    );
                    if ($locked) { $fail('این بازه (برای همین وعده) قبلاً فاکتور شده است.'); break; }
                    $dup = collect($d['entries'] ?? [])->contains(
                        fn ($e) => $e['date'] === $date && ($e['projectId'] ?? '') === $pj['id'] && (($e['meal'] ?? 'dinner') === 'lunch' ? 'lunch' : 'dinner') === $meal
                            && (int) $e['count'] === $c && (int) $e['amount'] === $a
                    );
                    if ($dup) { $fail('ردیف تکراری (همین تاریخ، وعده، پروژه، تعداد و مبلغ).'); break; }
                    $d['entries'][] = ['id' => $id(), 'date' => $date, 'meal' => $meal, 'projectId' => $pj['id'], 'restId' => $rs['id'],
                        'staff' => $st, 'customs' => $cu, 'misc' => $mi, 'miscNames' => trim((string) ($x['misc_names'] ?? '')),
                        'count' => $c, 'rate' => $rt, 'amount' => $a];
                    $added++;
                    break;

                case 'payments':
                    $date = S::normDate((string) ($x['date'] ?? ''));
                    if (! $date) { $fail('تاریخ شمسی معتبر نیست.'); break; }
                    $t = trim((string) ($x['kind'] ?? ''));
                    $kind = in_array($t, ['in', 'دریافت'], true) ? 'in' : (in_array($t, ['out', 'پرداخت'], true) ? 'out' : null);
                    if (! $kind) { $fail('kind باید in (دریافت) یا out (پرداخت) باشد.'); break; }
                    $pt = self::find($d[$kind === 'in' ? 'companies' : 'restaurants'] ?? [], $x['party'] ?? '');
                    if (! $pt) { $fail('طرف حساب پیدا نشد.'); break; }
                    $a = self::int($x['amount'] ?? 0);
                    if ($a < 1) { $fail('مبلغ معتبر نیست.'); break; }
                    $d['payments'][] = ['id' => $id(), 'kind' => $kind, 'pid' => $pt['id'], 'date' => $date, 'amount' => $a, 'note' => trim((string) ($x['note'] ?? ''))];
                    $added++;
                    break;

                default: // companies | projects | restaurants | foods  → افزودن یا به‌روزرسانی بر اساس نام
                    if ($name === '') { $fail('نام الزامی است.'); break; }
                    $list = $d[$res] ?? [];
                    $idx = null;
                    foreach ($list as $j => $e) {
                        if (self::key($e['name'] ?? '') === self::key($name)) { $idx = $j; break; }
                    }
                    $p = self::pct($x['profit_percent'] ?? '');
                    if ($p === false) { $fail('profit_percent نامعتبر است.'); break; }

                    if ($res === 'companies') {
                        $rec = ['name' => $name, 'nid' => trim((string) ($x['national_id'] ?? '')), 'econ' => trim((string) ($x['economic_code'] ?? '')),
                            'addr' => trim((string) ($x['address'] ?? '')), 'profit' => $p];
                    } elseif ($res === 'projects') {
                        $co = null;
                        if (trim((string) ($x['company'] ?? '')) !== '') {
                            $co = self::find($d['companies'] ?? [], $x['company']);
                            if (! $co) { $fail('شرکت خریدار پیدا نشد.'); break; }
                        } elseif ($idx === null) {
                            $fail('برای پروژه‌ی جدید، company الزامی است.'); break;
                        }
                        $t = trim((string) ($x['type'] ?? ''));
                        $rec = ['name' => $name, 'type' => $t === '' ? ($idx === null ? 'پروژه' : '') : (in_array($t, ['گمرک', 'customs'], true) ? 'گمرک' : 'پروژه'),
                            'loc' => trim((string) ($x['location'] ?? '')), 'companyId' => $co['id'] ?? '', 'profit' => $p];
                    } elseif ($res === 'restaurants') {
                        $rec = ['name' => $name, 'phone' => trim((string) ($x['phone'] ?? ''))];
                    } else {
                        $price = self::int($x['price'] ?? 0);
                        if ($price < 1) { $fail('قیمت معتبر نیست.'); break; }
                        $rec = ['name' => $name, 'price' => $price, 'code' => trim((string) ($x['code'] ?? ''))];
                    }

                    if ($idx === null) {
                        $list[] = ['id' => $id()] + $rec;
                        $added++;
                    } else {
                        foreach ($rec as $f => $v) {
                            if ($v !== '' && $v !== null) { $list[$idx][$f] = $v; }
                        }
                        $updated++;
                    }
                    $d[$res] = $list;
            }
        }
        return [$added, $updated, $errors];
    }
}
PHP

# ------------------------------------------------------------------- routes
cat > routes/api.php <<'PHP'
<?php

use App\Http\Controllers\Api\AuthController;
use App\Http\Controllers\Api\BatchController;
use App\Http\Controllers\Api\EntryController;
use App\Http\Controllers\Api\ImportExportController;
use App\Http\Controllers\Api\InvoiceController;
use App\Http\Controllers\Api\MasterController;
use App\Http\Controllers\Api\PaymentController;
use App\Http\Controllers\Api\ReportController;
use App\Http\Controllers\Api\SettingController;
use App\Http\Controllers\Api\UserController;
use Illuminate\Support\Facades\Route;

Route::post('/login', [AuthController::class, 'login'])->middleware('throttle:10,1');

Route::middleware('auth:sanctum')->group(function () {
    Route::get('/state', [\App\Http\Controllers\Api\StateController::class, 'show']);
    Route::put('/state', [\App\Http\Controllers\Api\StateController::class, 'update']);
    Route::get('/me', [AuthController::class, 'me']);
    Route::put('/me/credentials', [AuthController::class, 'credentials']);
    Route::get('/export/{res}', [ImportExportController::class, 'export']);
    Route::post('/import/{res}', [ImportExportController::class, 'import']);
    Route::post('/logout', [AuthController::class, 'logout']);
    Route::get('/lookups', [MasterController::class, 'lookups']);
    Route::get('/settings', [SettingController::class, 'show']);

    // بهره‌برداری (و مدیر)
    Route::middleware('role:operator')->group(function () {
        Route::apiResource('entries', EntryController::class)->except('show');
        Route::post('/batches/send', [BatchController::class, 'send']);
    });

    // بهره‌برداری + حسابداری
    Route::get('/batches', [BatchController::class, 'index'])->middleware('role:operator,accounting');

    // حسابداری (و مدیر)
    Route::middleware('role:accounting')->group(function () {
        Route::post('/batches/unsend', [BatchController::class, 'unsend']);
        Route::get('/invoices', [InvoiceController::class, 'index']);
        Route::post('/invoices/generate', [InvoiceController::class, 'generate']);
        Route::get('/invoices/{invoice}', [InvoiceController::class, 'show']);
        Route::put('/invoices/{invoice}', [InvoiceController::class, 'update']);
        Route::delete('/invoices/{invoice}', [InvoiceController::class, 'destroy']);
        Route::post('/invoices/{invoice}/reshuffle', [InvoiceController::class, 'reshuffle']);
        Route::post('/invoices/{invoice}/rebalance', [InvoiceController::class, 'rebalance']);
        Route::post('/invoices/{invoice}/approve', [InvoiceController::class, 'approve']);
        Route::post('/invoices/{invoice}/reopen', [InvoiceController::class, 'reopen']);
        Route::apiResource('payments', PaymentController::class)->only(['index', 'store', 'destroy']);
        Route::get('/parties', [ReportController::class, 'parties']);
        Route::get('/ledger', [ReportController::class, 'ledger']);
    });

    // مدیریت
    Route::middleware('role:admin')->group(function () {
        Route::get('/dashboard', [ReportController::class, 'dashboard']);
        Route::put('/settings', [SettingController::class, 'update']);
        Route::apiResource('users', UserController::class)->only(['index', 'store', 'update', 'destroy']);
        $res = 'companies|projects|restaurants|foods';
        Route::get('/master/{res}', [MasterController::class, 'index'])->where('res', $res);
        Route::post('/master/{res}', [MasterController::class, 'store'])->where('res', $res);
        Route::put('/master/{res}/{id}', [MasterController::class, 'update'])->where('res', $res)->whereNumber('id');
        Route::delete('/master/{res}/{id}', [MasterController::class, 'destroy'])->where('res', $res)->whereNumber('id');
    });
});
PHP

# ---------------------------------------------------------- frontend state API
cat > app/Http/Controllers/Api/StateController.php <<'PHP'
<?php

namespace App\Http\Controllers\Api;

use App\Http\Controllers\Controller;
use App\Models\Setting;
use Illuminate\Http\Request;

class StateController extends Controller
{
    public function show()
    {
        $raw = Setting::map()['catering_db'] ?? null;
        return ['state' => $raw ? json_decode($raw, true) : null];
    }

    public function update(Request $request)
    {
        $data = $request->validate(['state' => 'required|array']);
        $user = $request->user();
        $raw = Setting::map()['catering_db'] ?? null;
        $old = $raw ? json_decode($raw, true) : null;
        $new = $data['state'];

        // هر نقش فقط بخش‌های مربوط به کار خود را می‌تواند تغییر دهد.
        $allowed = match ($user->role) {
            'admin' => array_keys($new),
            'accounting' => ['entries', 'invoices', 'payments', 'seq'],
            'operator' => ['entries'],
            default => [],
        };
        if ($old === null && $user->role !== 'admin') {
            return response()->json(['message' => 'ابتدا مدیر سامانه باید داده اولیه را ایجاد کند.'], 403);
        }
        if ($old !== null) {
            foreach (array_unique(array_merge(array_keys($old), array_keys($new))) as $key) {
                if (! in_array($key, $allowed, true) && ($old[$key] ?? null) !== ($new[$key] ?? null)) {
                    return response()->json(['message' => 'اجازه تغییر این بخش را ندارید.'], 403);
                }
            }
        }

        Setting::put('catering_db', json_encode($new, JSON_UNESCAPED_UNICODE | JSON_THROW_ON_ERROR));
        return ['ok' => true];
    }
}
PHP

# ------------------------------------------------------------------- seeder
cat > database/seeders/DatabaseSeeder.php <<'PHP'
<?php

namespace Database\Seeders;

use App\Models\Company;
use App\Models\Food;
use App\Models\Project;
use App\Models\Restaurant;
use App\Models\Setting;
use App\Models\User;
use Illuminate\Database\Seeder;

class DatabaseSeeder extends Seeder
{
    public function run(): void
    {
        // ⚠️ بعد از اولین ورود حتماً رمزها را عوض کنید
        foreach ([['مدیر', 'admin@example.com', 'admin'], ['حسابدار', 'accounting@example.com', 'accounting'], ['بهره‌بردار', 'operator@example.com', 'operator']] as [$n, $e, $r]) {
            User::updateOrCreate(['email' => $e], ['name' => $n, 'role' => $r, 'password' => 'ChangeMe#1234']);
        }

        foreach ([
            'profit_percent' => 20, 'profit_method' => 'markup', 'vat_percent' => 10, 'invoice_start' => 201,
            'seller_name' => 'کبری خالقدادی ارخودی (تهیه غذا و کترینگ خالقدادی)',
            'seller_national_id' => '0749711566', 'seller_economic_code' => '07497115660001',
            'seller_address' => 'میمه - ریگنه کوچه شهید احمدرضا',
        ] as $k => $v) {
            Setting::query()->where('key', $k)->exists() || Setting::put($k, $v);
        }

        foreach ([['چلو قیمه', 7000000], ['استانبولی مخصوص', 7000000], ['سبزی پلو ماهی', 9000000], ['زرشک پلو با مرغ', 8000000]] as [$n, $p]) {
            Food::firstOrCreate(['name' => $n], ['price' => $p]);
        }
        $c = Company::firstOrCreate(['name' => 'سرمایه گذاری عمرانی و بین المللی طوسا'], [
            'national_id' => '10380372771', 'economic_code' => '10380372771',
            'address' => 'مشهد بلوار جانباز برج پاژ ساختمان اداری 2 طبقه 10 واحد 1010',
        ]);
        Project::firstOrCreate(['name' => 'ایکس ری چابهار'], ['type' => 'project', 'location' => 'چابهار', 'company_id' => $c->id]);
        Restaurant::firstOrCreate(['name' => 'کترینگ خالقدادی'], ['phone' => '09058851523']);
    }
}
PHP

# ------------------------------------------------------------------- README
cat > README.md <<'MD'
# Catering Backend (Laravel 12 / PHP 8.4)

API سامانه تجمیع و فاکتور کترینگ با سه نقش: `admin` (مدیریت) ، `accounting` (حسابداری) ، `operator` (بهره‌برداری).

## اجرا
```bash
php artisan migrate --seed
php artisan serve        # http://127.0.0.1:8000/api
```
کاربران اولیه (رمز: `ChangeMe#1234` — حتماً تغییر دهید): `admin@example.com` ، `accounting@example.com` ، `operator@example.com`.
پایگاه‌داده پیش‌فرض SQLite است؛ برای MySQL مقادیر `DB_*` را در `.env` تنظیم کنید.

## احراز هویت
`POST /api/login {email,password}` → `token` ؛ در بقیه درخواست‌ها: `Authorization: Bearer <token>` و `Accept: application/json`.

## مسیرها
| نقش | مسیر |
|---|---|
| همه | `GET /me` · `POST /logout` · `GET /lookups` · `GET /settings` |
| operator | `GET/POST/PUT/DELETE /entries` · `POST /batches/send` |
| operator, accounting | `GET /batches?sent=1&invoiced=0` |
| accounting | `POST /batches/unsend` · `GET /invoices` · `POST /invoices/generate {project_id,period_key}` · `GET/PUT/DELETE /invoices/{id}` · `POST /invoices/{id}/reshuffle｜rebalance｜approve｜reopen` · `GET/POST/DELETE /payments` · `GET /parties` · `GET /ledger?type=c｜r&id=` |
| admin | `GET /dashboard` · `PUT /settings` · `/users` · `/master/{companies｜projects｜restaurants｜foods}` (CRUD) |

admin به همه مسیرها دسترسی دارد. تاریخ‌ها شمسی و به شکل `1405/09/11` هستند (ارقام فارسی هم پذیرفته می‌شود). مبالغ به ریال.

## ورود و خروجی اطلاعات (Excel / API)
در رابط کاربری، کنار هر بخش دکمه‌های «ورود از اکسل» ، «خروجی اکسل» و «فایل نمونه» وجود دارد.
برای API:
```bash
# خروجی JSON یا CSV (?format=csv)
curl https://YOUR-APP/api/export/entries -H "Authorization: Bearer TOKEN" -H "Accept: application/json"
# ورود (dry_run=true فقط اعتبارسنجی می‌کند)
curl -X POST https://YOUR-APP/api/import/entries -H "Authorization: Bearer TOKEN" -H "Accept: application/json" -H "Content-Type: application/json" \
  -d '{"rows":[{"date":"1405/09/11","project":"نام پروژه","restaurant":"نام رستوران","count":9,"amount":63000000}]}'
```
منابع خروجی: `entries companies projects restaurants foods payments invoices` — منابع ورودی: همه به‌جز `invoices`.
شرکت/پروژه/رستوران/غذا بر اساس **نام** افزوده یا به‌روزرسانی می‌شوند؛ ثبت روزانه و دریافت/پرداخت همیشه ردیف جدید می‌سازند.
`projects` فیلد `profit_percent` (درصد سود اختصاصی پروژه) را می‌پذیرد.

## حساب کاربری
`PUT /api/me/credentials {current_password, username?, password?, password_confirmation?}` — تغییر نام کاربری/رمز توسط خود کاربر.
مدیر: `PUT /api/users/{id} {name?, email?, role?, password?}`. نام کاربری می‌تواند هر متنی باشد (فقط ایمیل نیست).

## منطق محاسبه (`app/Services/InvoiceService.php`)
1. ردیف‌های هر پروژه در بازه‌های ۱ تا ۱۰ ، ۱۱ تا ۲۰ و ۲۱ تا آخر ماه تجمیع می‌شوند (`period_key`).
2. پس از `batches/send` بازه برای حسابداری قفل می‌شود.
3. هدف فروش = جمع خرید × (1+٪سود) (یا خرید ÷ (1−٪) در روش `margin`). اولویت درصد سود: سود اختصاصی پروژه ← سود اختصاصی شرکت ← درصد پیش‌فرض.
4. برای هر ردیف یک غذای تصادفی از منو انتخاب می‌شود؛ قیمت ثابت می‌ماند و فقط تعداد پرس فروش (`sold`) تنظیم می‌شود.
5. فاکتور پیش‌نویس قابل ویرایش است؛ با `approve` وارد حساب دریافتنی شرکت می‌شود.
MD

# ------------------------------------------------------------- frontend deploy
mkdir -p public
if [ -f "$REPO_ROOT/frontend/index.html" ]; then
  cp "$REPO_ROOT/frontend/index.html" public/app.html
else
  echo "⚠️ فایل frontend/index.html پیدا نشد؛ آن را در public/app.html کپی کنید."
fi
cat > routes/web.php <<'PHP'
<?php

use Illuminate\Support\Facades\Route;

$page = fn () => response()->file(public_path('app.html'), ['Content-Type' => 'text/html; charset=UTF-8']);
Route::get('/', $page);
Route::get('/app', $page);
PHP

php artisan migrate --seed --force
echo
echo "✅ آماده شد.  اجرا:  cd $(basename "$PWD") && php artisan serve"
echo "   کاربر مدیر: admin@example.com  /  ChangeMe#1234  (رمز را تغییر دهید)"
