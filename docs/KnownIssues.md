# Known issues

Tracked bugs/gaps that are known but deliberately not fixed yet, with enough detail to pick back up
later. When one gets fixed, remove its entry (the fix's commit message/PR is the record, not this
file). Keep entries short: state the problem, why it's deferred, and where to look — don't restate
an entire investigation's blow-by-blow here once the fix lands, and don't leave "fixed" bullets
sitting around as history. General i18n extraction conventions/gotchas (not bugs) live in
`docs/I18n-Extraction-Gotchas.md` instead of here.

## Minitest feature specs (`test/features/`) can't load — Capybara spec DSL, not a browser/asset gap

All three `test/features/*_test.rb` files use Capybara's spec DSL (`feature`/`scenario`) at the top
level, but the installed `minitest-rails` gem only aliases those onto `ActionDispatch::SystemTestCase`
(`.../gems/minitest-rails-6.1.1/lib/minitest/rails/capybara.rb`), not onto a plain `describe` block.
Every `scenario` call raises `NoMethodError` at load time, and `bin/rails test` (no args) loads all
three, blocking every other Minitest file unless `test/features` is excluded from the run.

Not a missing browser driver — only bare `capybara` is in the Gemfile (no selenium/cuprite), so
`Capybara.default_driver` is the headless, JS-free `:rack_test`, which is enough for what these files
do. Fix: swap `feature`/`scenario`/`must_have_content` for plain `test "..." do` +
`Capybara::Minitest::Assertions`, and wire up route helpers + a configured `Capybara.app` in
`test/test_helper.rb` (currently only `require "minitest/rails/capybara"`). Two of the three files
have most of their bodies already commented out, so the payoff is small until someone also writes the
tests back in. No CI runs either test suite today (`.github/workflows/` is release-only), which is why
this drifted unnoticed.

## Admin/parent-created-user signup crashes sending the confirmation email (blank SMTP "From")

`RegistrationsController#create`'s admin/parent-created-user branch (`has_mdp` truthy, found while
testing the `has_mdp` boolean-coercion fix) calls `Devise::Mailer.confirmation_instructions(...)
.deliver_now` directly — the gem's base mailer class, not the app's `DeviseMailer` subclass
(`app/mailers/devise_mailer.rb`), which sets `mail.from ||=
Parameter.get_value("app.application_mailer.default_from")`. `Devise::Mailer` inherits straight
from `ActionMailer::Base` with no `from` set in its own code — **but** `config/initializers/
40-dynamic-smtp-config.rb` registers a global `Mail` interceptor
(`ActionMailer::Base.register_interceptor(EmailConfigInterceptor)`, which is process-wide via
`Mail.register_interceptor`, not scoped to one mailer class) whose `delivering_email` hook runs
before actual delivery for *every* mailer and sets `message.from = Parameter.get_value(
"app.application_mailer.default_from") if message.from.nil?` — the same fallback `DeviseMailer`
uses, applied regardless of mailer class. So this branch raises `ArgumentError: SMTP From address
may not be blank` only if that `Parameter` is itself blank in the current environment (a config
state, not a guaranteed code bug) — **not** "every time, in every environment" as an earlier
version of this entry claimed (corrected per `/code-review high 227`'s finding). Still worth using
`DeviseMailer.confirmation_instructions` for consistency with the rest of the app's confirmation/
reset-password mail, but it's not a live crash unless that Parameter is unset. Not fixed here — out
of scope for the `has_mdp` coercion fix that surfaced it; see `app/controllers/registrations_controller.rb`.

## `RegistrationsController#create`'s admin/parent-created-user branch has no authorization boundary

`RegistrationsController` extends `Devise::RegistrationsController` directly and never runs
`authenticate_user!` or any other authorization check — unlike most of the rest of the app. The
`has_mdp: true` branch (no password required, `resource.save` + immediate `sign_in(resource)`) is
reachable by any anonymous client sending a genuinely correct JSON boolean, no coercion trick
needed — this was true before, during, and after all of this session's `has_mdp` coercion work
(PRs #226/#227), which only closed ways of tricking a *public self-registration* request into
reaching this branch by mistake; it never added (and was never meant to add) an authorization
boundary around the branch itself. `verify_recaptcha(action: "sign_up")` runs unconditionally at
the top of `#create`, which is some anti-automation friction, but not account-level authorization.
Found during `/code-review high 227`'s round-4 pass. Needs a product/security decision before any
code change: is "anyone can pre-create a passwordless, auto-signed-in account via `has_mdp: true`"
actually intentional (e.g. a deliberate "someone sets up this account, the real user sets their own
password on first login" flow — `first_connection`/`has_verified_infos` are named exactly like
that), or does this branch need a real caller-identity/authorization check it's currently missing
entirely? Not fixed here — well out of scope for a coercion-bug fix, and the right answer depends
on product intent, not just code.

## `User#flip_flags` unconditionally undoes the admin/parent-created-user flow's own flag assignment

`RegistrationsController#create` sets `resource.first_connection = has_mdp` and
`resource.has_verified_infos = !has_mdp` immediately before `resource.save` (intent: an
admin/parent-created account should have `first_connection: true` — the real user must set a
password on their first login — and `has_verified_infos: false` until they do). But `User` has an
**unconditional** `before_save :flip_flags` (`app/models/user.rb:84`, wired with no `if:`/`unless:`
guard) whose body (`app/models/user.rb:269-272`) always sets `first_connection = false` and
`has_verified_infos = true` on every save — overriding the controller's assignment moments earlier
to the exact opposite values, every time, for every user, not just admin/parent-created ones.
Reproduced directly via `rails runner` during `/code-review high 227`'s round-4 pass: saving a User
with `first_connection: true, has_verified_infos: false` persists as `false, true` regardless. This
means the "require a password on first login" mechanism this flag pair is named for may never have
actually worked for any admin/parent-created user, in this app's entire history — a real,
pre-existing bug, unrelated to and not introduced by any of this session's `has_mdp` work. Not fixed
here — needs its own investigation into why `flip_flags` exists unconditionally (was it meant to be
conditional, e.g. only on a user's own first real sign-in, and that guard was lost at some point?)
before guessing at a fix.

## The normal public-signup branch discards its own `first_connection`/`has_verified_infos` assignment entirely

A third, independent reason the two lines above (`resource.first_connection = has_mdp`,
`resource.has_verified_infos = !has_mdp`) don't take effect — this one specific to the normal
public self-registration path (`elsif !has_mdp` → `super`), not the admin/parent one. Devise's own
`RegistrationsController#create` (the `super` this branch calls) starts with `build_resource(
sign_up_params)`, and `build_resource` (`devise-4.9.4`'s `app/controllers/devise/
registrations_controller.rb:99`) is `self.resource = resource_class.new_with_session(hash,
session)` — it reassigns `self.resource` to a **brand-new** `User` instance, discarding the one
`RegistrationsController#create` already built and set those two fields on earlier in the method.
Confirmed by reading the installed `devise-4.9.4` gem source directly. So for a normal public
signup specifically, the assignment isn't just overridden by `flip_flags` (the entry above) — the
whole object it was set on is thrown away before `resource.save` even runs, and the saved record
gets the plain column defaults instead (`first_connection` defaults `true`, `has_verified_infos`
defaults `false`, per `db/schema.rb` — note this happens to be the *opposite* pairing from what
`has_mdp: false` was trying to set, by coincidence of the defaults, not by design). The other two
branches (`if has_mdp` — validation-failure 406 path, and the `else` — admin/parent full-resource
build) never call `super`, so only `flip_flags` affects them. Found by a late-arriving review
sub-agent during the `has_mdp` coercion work. Pre-existing, unrelated to and not introduced by any
of this session's work. Not fixed here — same reasoning as the `flip_flags` entry: needs its own
look at what these two lines in `#create` were actually meant to accomplish before fixing either.

## Frontend dependencies: major-version bumps still pending

Surveyed 2026-08-27, updated after `feat/bump-shakapacker` (2026-09-05) cleared most of the list:
the webpack+babel+postcss toolchain was replaced by rspack+swc, React went 16→17, several
libraries were bumped across majors, and a few unmaintained ones were dropped. Re-checked
2026-09-14 — `shakapacker` (10.3.2), `jsdom` (30), `sass-loader` (17.0.1), `react-select` (5.x,
current latest), and `prettier` (3.9.6) are already done; removed from the list below. What's
left:

- **React 17 → 19** — both majors now done; see `docs/Modernization-Roadmap.md` items 14 and 15.
- `react-switch`/`react-loader-spinner`/`react-toastify` were all in the "pending version bump"
  bucket — all three now done (`7.1.0` on `chore/bump-react-switch`, `8.0.2` on
  `chore/bump-react-loader-spinner` PR #140, `11.1.0` on `chore/bump-react-toastify`). `react-
  autosuggest` was also in this bucket, but turned out to be a dead dependency instead — removed
  outright; see `docs/OrphanedCode.md`.
- Independent, real API-surface jump still pending: `bootstrap` 4→5 (drops jQuery, markup/class
  changes — watch for the transitive `bootstrap@3` pull-in that bit `feat/bump-shakapacker` once
  already). `sweetalert2` 7→11 is done (`^11.26.25`, PR #99, see roadmap item 7).
- Smaller/lower priority: `jquery` 3→4.

## Devise passwords/edit — reachable but unlinked, not dead

`app/views/devise/passwords/edit.html.erb` is still rendered by Devise's own stock route
(`edit_user_password_url` → `PasswordsController#edit`), but the app's own reset-password email
(`DeviseMailer#reset_password_instructions`) links to a different, custom route
(`edit_password_url` → `UsersController#edit_password`) instead. Not dead code — just unlinked
from the one email flow that would normally lead there. Unclear if intentional; not touched.

## Rubocop backlog

`rubocop` was added 2026-08-26; a safe-autocorrect pass plus a case-by-case triage of
`Lint/DuplicateMethods`/`Lint/MissingSuper`/`Style/ClassVars` and a full audit of
`Style/FrozenStringLiteralComment` have all landed. New offenses accumulate over time as code and
cops change, so counts here are a snapshot, not a target to re-hit exactly. A second safe-
autocorrect batch (2026-12-13) cleared 29 more cops (`Style/RedundantInterpolation`,
`Style/SymbolProc`, `Style/NumericPredicate`, `Style/ZeroLengthPredicate`, `Style/SafeNavigation`,
`Style/ClassAndModuleChildren`, `Style/StringConcatenation`, `Style/ReduceToHash`,
`Style/InverseMethods`, `Style/CollectionQuerying`, `Lint/RedundantSafeNavigation`,
`Style/HashEachMethods`, `Style/MapIntoArray`, `Style/AndOr`, `Style/GlobalStdStream`,
`Lint/NonAtomicFileOperation`, `Style/SpecialGlobalVars`, `Style/PreferredHashMethods`,
`Style/ComparableBetween`, `Style/RaiseArgs`, `Style/FloatDivision`, `Style/SingleArgumentDig`,
`Style/SlicingWithRange`, `Style/MutableConstant`, `Style/For`, `Lint/SafeNavigationChain`,
`Lint/AmbiguousRange`, `Lint/UselessMethodDefinition`, `Style/HashFetchChain`,
`Style/ClassEqualityComparison`), taking the count from 967 to **689 offenses across 173 files**
(`bundle exec rubocop`, 2026-12-13), none of them from those 29 cops or the four from the first
pass. One real regression was caught in review before merging (not in the committed diff):
`Lint/UselessMethodDefinition`'s autocorrect deleted `User#set_reset_password_token`, whose only
purpose is flipping that method's visibility from `protected` (inherited from
`Devise::Models::Recoverable`) to `public` — `UsersController` calls it externally. Restored with a
`# rubocop:disable Lint/UselessMethodDefinition` + explanatory comment, same pattern as the existing
`Lint/MissingSuper` exceptions in `app/mailers/liquid_drops/*.rb`. A third pass (2026-12-13) cleared
the full `Layout/LineLength` backlog by hand (rubocop's corrector only reflows a handful
mechanically; the other ~230 needed a human call on how to wrap) across 93 files in
`app/controllers`, `app/models`, `app/services`, `app/jobs`, `app/listeners`, `app/mailers`,
`config`, `db/seeds`, `lib/elvis`, `lib/tasks`, `spec`, and the `Gemfile`, taking the count to
**347 offenses across 123 files**, zero of them `Layout/LineLength`
(`bundle exec rubocop`, 2026-12-13). One dead, fully-commented-out block in
`db/seeds/deduplicate_payment_schedules.rb` embedding raw JSON data snapshots (individual lines up
to ~26k chars) got a `# rubocop:disable Layout/LineLength` instead of being mangled. A fourth pass
(2026-12-13) cleared the full `Naming/VariableName` backlog (79 offenses across 18 files) by hand —
this cop has no `AutoCorrector` in rubocop 1.90 despite being autocorrect-eligible-looking, so `-A`
is a no-op for it. Renames were scoped strictly to local/block/instance variables and the two
method parameters rubocop's own offenses targeted directly; camelCase hash/params keys that mirror
the frontend's JSON/FormData contract (e.g. `school_params["bankHolidaysZone"]`,
`params[:activityId]`) were left untouched. Incidentally also cleared 3 offenses from
`Naming/MethodParameterName`/`Naming/BlockParameterName` (same identifiers, different cops) and
fixed 2 files' `Layout/MultilineMethodCallIndentation`/`Layout/FirstHashElementIndentation`
continuation-line drift caused by the renamed identifiers changing column widths. Taking the count
to 265 offenses across 115 files. A fifth pass (2026-12-13) cleared the full
`Naming/AccessorMethodName` backlog (41 offenses across 22 files) by hand — this cop has no
`AutoCorrector` either, and unlike the previous passes it needed a per-offense judgment call rather
than a mechanical rename: most of the 27 controller offenses are Rails actions whose method name
is also their `config/routes.rb` `to:` target. Where that route uses the repo's usual explicit
`get/post "path", to: "controller#action"` form, the URL path is a separate literal string from the
Ruby method name, so 21 of them were renamed with only the `to:` mapping updated to match (URL,
any `as:` helper, and any frontend fetch/axios call — which all hit the literal path, never the
method name — are unaffected). Two stayed disabled with a reason comment instead:
`RemoveController#get_references` (also named directly in a request/controller spec and in
`app/models/application_record.rb`'s comments) and `PlanningController#get_intervals` (named in
`app/models/time_interval.rb`, a request spec, and frontend comments; its own body also has a
local `intervals` var that would collide with a same-named method). One rename
(`UsersController#get_hours_sheet`) could not become the bare `hours_sheet` the cop's naming
would suggest — that name was already taken by a different, pre-existing action in the same
controller — so it became `#hours_sheet_data` instead; caught by grepping for duplicate `def`s
after each rename, not by rubocop itself (a silently-overridden method isn't a lint error). The 14
model-method offenses were all genuinely safe (no route involvement), but one
(`User#get_options` → `#activity_options` rather than the cop-suggested bare `#options`) also
needed a non-default name: the sibling method `#list_of_options` has a local variable named
`options`, and a same-named method call there would have silently resolved to that local instead
of recursing, turning `options << get_options` into a self-referential no-op. Taking the count to
**226 offenses across 103 files** (`bundle exec rubocop`, 2026-12-13). A sixth pass (2026-12-14)
investigated the full `Lint/UnusedBlockArgument` backlog (29 offenses across 9 files: 7
`app/listeners/*.rb` files plus `spec/requests/payments_controller_{formula,option}_activities_spec.rb`).
All 29 turned out to be `EventHandler.<domain>.<event>.subscribe { |sender:, args:| ... }` blocks
(see `docs/EventListeners.md`) — `Event#subscribe` (`lib/elvis/event.rb`) inspects `block.parameters`
and raises at subscribe time unless the block has exactly these two required keyword parameters, and
because they're keyword (not positional) parameters, Ruby also binds them by name at the
`block.call(sender: ..., args: ...)` call site, so the cop's own suggested fixes — dropping the
parameters entirely, or renaming unused ones to `_sender`/`_args` — both break the app. Confirmed
empirically with a throwaway `bin/rails runner` script subscribing a zero-arg block through both the
sync and async (job-based) paths: both raised `RuntimeError: block must have 2 parameters: sender:
Object, args: Hash` immediately. Fixed via a `Lint/UnusedBlockArgument`-scoped `Exclude:` in
`.rubocop.yml` (not a code change) covering `app/listeners/**/*` and the two spec files, with a
comment explaining why. Taking the count to **197 offenses across 94 files** (`bundle exec rubocop`,
2026-12-14), zero of them `Lint/UnusedBlockArgument`. A seventh pass (2026-12-15) cleared the
combined `Naming/PredicatePrefix`/`Naming/PredicateMethod` backlog (36 offenses across 21 files) by
hand — neither cop has an `AutoCorrector` in rubocop 1.90. Most offenses were straight renames (drop
the `has_`/`is_` prefix, and/or append `?`) with every call site updated, including two routed
controller actions (`TimeIntervalController#overlap_room?`/`#overlap_teacher?`,
`ConsentDocumentsController#consented?`) whose `config/routes.rb` entries already use the decoupled
`get/post "path", to: "controller#action"` form, so only the `to:` mapping needed updating, same
precedent as the `Naming/AccessorMethodName` pass. 12 offenses across 9 files were left disabled
with a reason instead (3 of the 9 methods below trip both cops at once): 4 methods
(`ActivityRef#is_default_in_kind?`, `Coupon#has_any_discount`,
`FormuleItem#is_for_kind`, `Season#is_next`) are serialized verbatim as JSON keys via
`as_json(methods: [...])` and read by that literal name in a frontend component, so renaming would
need a paired frontend change out of scope for this mechanical batch; 2 (`CheckUniqGroup#execute`,
`StartupReporter#execute`) are this app's standard service-object entry-point name (~34 services
use it), not a predicate; 2 (`ActivityRefController#update_associated_objects`,
`Elvis::Event#unsubscribe`) are side-effecting actions whose boolean return is a success flag, not a
pure query (same convention as `ActiveRecord#destroy`); and 1
(`Elvis::ConstantLike::InstanceMethods#built_in`) is both JSON-key-exposed and shadowed on models
that have a real `built_in` DB column. Taking the count to **161 offenses across 81 files**
(`bundle exec rubocop`, 2026-12-15), zero of them `Naming/PredicatePrefix`/`Naming/PredicateMethod`.
An eighth pass (2026-12-15) cleared the combined `Naming/MethodName`/`Naming/MethodParameterName`
backlog (22 offenses across 14 files) by hand — neither cop has an `AutoCorrector` in rubocop 1.90.
The `Naming/MethodParameterName` half (9 offenses: short positional params like `d`, `pm`, `u`, `v`,
`s` in `application_helper.rb`, `user_helper.rb`, `plugin.rb`, `setting.rb`, `user.rb`,
`plugin_loader.rb`) was a safe rename in every case — positional parameters are never referenced by
name at the call site. One rename (`Elvis::PluginLoader.db_load`'s `p` → `plugin`) had to become
`plugin_params` instead, since the method already has a `.each do |plugin|` block variable later in
its body that the obvious name would have shadowed. The `Naming/MethodName` half (13 offenses) needed
more judgment: `EventsRulesController#searchUser` is unrouted entirely (safe rename);
`UsersController#createStudent` already used the decoupled `get/post "path", to:
"controller#action"` route form, so only the `to:` mapping changed; `FamilyMemberUsers
.addFamilyMemberWithConfirmation` and `Users::CsvImportHandler#addMessageReport`/`#addErrorRow` are
plain methods with every call site updated. `LayoutMailer#getSchoolLogo` → `#school_logo_html`
doesn't call `mail` (it returns an HTML string into a Liquid merge-vars hash built by 11 mailer
subclasses), so it's a plain rename across all 12 files despite living in a mailer class.
`DroppletTestMailer#droppletTest` does call `mail` with an implicit template lookup, which normally
blocks a rename, but it has no file-based view anywhere in the repo and no seeded
`NotificationTemplate` row in `db/seeds.rb`, so there's nothing checked in to go stale; renamed in
lockstep with the linked `test/mailers/previews/dropplet_test_preview.rb#droppletTest` that calls it.
`LiquidDrops::ActivityDrop` (a `Liquid::Drop`, dispatched by exact method name from `.liquid`
template variable lookups, never from a literal Ruby call site) needed checking actual template
content rather than grepping for Ruby call sites: `#refKind` has zero references anywhere (no
`.liquid` file, no seeded template body, no Ruby caller) and was renamed to `#ref_kind`; `#startDate`
is referenced verbatim as `{{activity.startDate}}` in two `db/seeds.rb`-seeded `NotificationTemplate`
bodies (`activity_assigned_mailer/activity_assigned`, `activity_proposed_mailer/activity_proposed`)
whose DB rows aren't re-synced from source, so it was left as-is with a
`# rubocop:disable Naming/MethodName` + reason instead. The `addErrorRow` → `add_error_row` rename
(2 characters longer) also shifted its call sites' opening column out from under their own
continuation-line arguments, introducing 3 `Layout/ArgumentAlignment` offenses that got fixed in the
same pass. Taking the count to **139 offenses across 71 files** (`bundle exec rubocop`, 2026-12-15),
zero of them `Naming/MethodName`/`Naming/MethodParameterName`. A ninth pass (2026-12-15) cleared
the full `Style/OptionalBooleanParameter` backlog (19 offenses across 12 files) by hand — this cop
is a method-signature shape change, not a rename (`def foo(flag = false)` →
`def foo(flag: false)`), so every call site passing that boolean positionally needed converting to
keyword-call syntax or the app would raise `ArgumentError` the first time that path ran. The
highest-risk case, `Event#subscribe`'s `async` param (`lib/elvis/event.rb`), is called positionally
across 24 sites (`app/listeners/*.rb`, `app/models/event_subscription.rb`,
`spec/lib/event_spec.rb`) — all converted to `.subscribe(async: true/false)`, verified via the full
`spec/listeners/`+`spec/lib/event_spec.rb`+`spec/lib/event_handler_spec.rb` suite plus a manual
per-call-site trace. Two methods needed reordering, not just conversion, since Ruby requires
optional positional params before keyword params: `Activities::RegisterStudentToActivityInstances
#initialize`'s `is_option` moved after its trailing `from_date`/`to_date`, and
`ActivityApplications::FindActivitySuggestions#initialize`'s `do_format` moved after `mode`; both
call sites updated to match. `AuthorizationEndpoint#initialize` (`lib/authorization_endpoint.rb`)
has zero call sites anywhere in the repo — `config/routes.rb`'s `oidc` namespace routes to an
`Oidc::AuthorizationsController` that doesn't exist in this codebase — so only the signature
changed, nothing to update. Taking the count to **120 offenses across 65 files**
(`bundle exec rubocop`, 2026-12-15), zero of them `Style/OptionalBooleanParameter`.
What's left:

- The remaining offenses are spread across cops needing real code changes rather than reformatting
  (a long tail of *unsafe*-correctable style cops) — a future, more surgical pass, not a blind `-A`.
- `Style/Documentation` is disabled in `.rubocop.yml` (conflicts with this repo's no-boilerplate-
  comments convention) — not a backlog item, a deliberate config choice.
- 17 `Lint/Syntax` offenses in `lib/generators/elvis_plugin_model/templates/migration.rb` are not a
  real offense — it's an ERB-templated generator source with a `.rb` extension, never valid
  standalone Ruby.

## Translated UI frozen at construct/mount time (harmless — locale switch is a full page reload)

Several components resolve `t(...)` once — in a constructor, `componentDidMount`, or a module-level
call — and store the result in `state`/a closure instead of re-deriving it on `render()`, so an
in-page `i18n.changeLanguage()` wouldn't update them. **This is currently harmless everywhere it
occurs**: this app's language switcher (`LocaleController#update`) does a full server-side
PATCH+redirect, so no React island survives an actual locale change. It becomes a real bug only if
something ever calls `i18n.changeLanguage()` in-page, or two differently-localized islands render on
the same page at once. Fix (if it ever matters) is mechanical: move the string resolution into
`render()`/a live `useTranslation()` read.

Affected, for whoever eventually does that pass:
- `DuePaymentList.jsx`, `PaymentList.jsx`, `PaymentScheduleList`, `activities/ActivityRefKind.jsx`,
  `activities/Instruments.jsx`, `parameters/BaseDataTable.jsx` (can't be `withTranslation`-wrapped,
  ~15 CRUD tables extend it), the 7 `parameters/Practice/*.jsx` CRUD tables,
  `parameters/Payments/{PaymentsMethods,PaymentsStatus}.jsx`,
  `parameters/Evaluations/EvaluationLevels.jsx`, `parameters/Rooms/Localisations.jsx` — all build
  react-table `columns`/messages with the constructor's `t`.
- The 5 `*Parameters.jsx` tab wrappers (`Community`/`Payments`/`Practice`/`Plannings`/
  `Evaluations`/`Activities`/`ActivityApplications` — all of `parameters/<Domain>/<Domain>Parameters.jsx`)
  used to freeze their tab names at whatever read `t(...)` once: either the wrapper's own
  constructor (`Community`/`Payments`/`Practice`/`Evaluations`, before the jsx-to-tsx batch 1
  conversion) or `BaseParameters`'s own `componentDidMount`-era constructor read of
  `props.tabsNames`. Since that conversion (`parameters/BaseParameters.tsx`), the wrapper side of
  that is gone — all 5 are now plain functions calling `useTranslation` live, with only
  `PlanningsParameters.jsx` still built as one (it never had a constructor; it already passed
  `tabsNames` as a prop before the conversion). The freeze itself didn't go away, though — it's
  now fully centralized in `BaseParameters.tsx`'s `tabsNamesRef = useRef(tabsNames)`, which still
  only reads its `tabsNames` prop once, deliberately (see the playbook's "componentDidMount-only"
  trap). This leaves `BaseParameters.tsx` internally inconsistent: `tabsNames` is frozen via that
  `useRef`, while `divObjects` is kept live (plain prop read / a prop-sync effect, depending on
  which lands first). A hypothetical in-page language change would show stale tab labels over
  fresh panes. Not fixed here — the freeze is the playbook's deliberate trade-off, preserving the
  original class's "once-only" semantics; this bullet is just updated to describe where the
  staleness actually lives now.
- `courses/LessonList.tsx`'s `message.title` default (resolved once in a `useState` lazy
  initializer, mirroring its former constructor); its 12 table column headers are already
  rebuilt on every render.
- `frontend/components/common/baseDataTable/BaseDataTable.jsx` — a fetch-error message is resolved
  once and stored in state, so it can show the previous language's text until the next fetch.

Two extra wrinkles worth flagging on top of the general pattern (not just "same as above"):
- Several of the tables above (`parameters/Practice/*`, `parameters/Payments/*`,
  `EvaluationLevels.jsx`, `Localisations.jsx`) call `this.props.t` **live** inside `deleteStatus()`
  while their `columns`/`Cell` closures stay frozen — an in-page language change would show a
  mixed-language table (frozen headers, live delete-confirm dialog).
- `Localisations.jsx` additionally reads live `this.props.t` for the `common:reactTable.*`
  pagination props in `render()` while `state.columns` stays frozen — three different freshness
  states on one table.

## Known duplicate translation keys (intentional, not deduped)

Each is a separate key expressing the same concept in a different namespace/component, kept apart to
avoid a cross-domain restructuring outside any single extraction batch's scope:
- "No level set": `activityApplications:summaryActivity.notSpecified`,
  `courses:lessonList.userRow.notSpecified`, `planning:levelDisplay.notIndicated`.
- `common:kindsLabel` duplicates `planning:kinds` (Cours/Course, Option, Évaluation/Evaluation).
- `activityChoice.*`/`formulaChoice.*`/`selectedActivitiesTable.*`/`validation.col*` in
  `activityApplications.json` redeclare "Récapitulatif"/"Durée"/"Tarif estimé"/"Rechercher" per
  component; "no activity selected" has three near-duplicate keys across the same three namespaces.

A shared sub-block per namespace would fold each of these — not attempted piecemeal to avoid
restructuring ad hoc across already-merged domains.

## A few small, deliberately-deferred product/UX calls

- `parameters/Payments/AdhesionSettings.jsx` / `AdhesionEditModal.jsx`: `initialValues.label`
  defaults to the translated string `t("payments.adhesion.modal.defaultLabel")`. If an EN-locale
  admin leaves the field untouched, that literal English string gets persisted as data — should be
  an explicit server-side default, not a client i18n key.
- `frontend/components/utils/StopReasons.ts`'s `unsuitableLevel` (id 2) and `levelNotSuitable` (id 8)
  render identical text in both fr and en — two dropdown options a user can't tell apart. Faithfully
  preserved as-is during extraction (not a content redesign); needs a product decision on whether one
  should be reworded or merged.
- The seeded `label` columns on `PaymentStatus`/`DuePaymentStatus`/`ActivityApplicationStatus`/
  `PaymentMethod`/`EvaluationLevelRef` remain hardcoded French — deliberately out of scope for the
  i18n rollout. They're DB rows (`find_or_create_by!` at class load) that are admin-editable at
  runtime, closer to `Parameter`/`NotificationTemplate` per-instance content than static UI chrome.
  Same shape, confirmed during a 2026-12-07 manual QA pass on an EN-locale account: `ConsentDocument.content`
  (`db/seeds.rb:112-116`, e.g. the GDPR/image-rights/newsletter consent text on `/users/:id/edit`) and
  `Question.select_values` (`db/seeds.rb:45` etc., e.g. "1 an;2 ans;3 ans..." in the new-student level
  questionnaire) are both still hardcoded French and still user-visible on an EN account, for the same
  reason — admin-editable seeded content, not static UI chrome.
- `frontend/tools/format.tsx`'s `toFullDateFr` always renders `<weekday> <day> <month> <year>`
  (French field order) even in English mode, rather than a US-style "January 12, 2026". Defensible
  given the function name and its one consumer (`planning/CreateActivityModal.jsx`'s date header) —
  flag if this function's scope ever grows.
- `HoursSheet.jsx` passes `this.props.minYear`/`maxYear` straight to `DateFilter.tsx`'s
  `RangedSelect`, which throws if either arrives as a non-integer. Not currently reachable
  (`users_controller.rb`'s `@min_year`/`@max_year` are always Ruby `Integer`s), but a fragile
  implicit contract — harden with a `Number(...)` coercion if that ever changes.
- `PluginActivationModal.jsx`'s `handleConfirm` does `await handleSaveAndRestart()`, but that
  function is synchronous (fires an async API call internally and returns `undefined`) — the
  `await` resolves immediately, before the actual save completes. Its `.success`/`.error`
  callbacks (not the `await`) drive `closeModal()`, so this is harmless today, but the `await`
  reads as if it's waiting for the save to finish and doesn't.
- `planning/Planning.jsx`'s `beforeDeleteSchedule` prop (`:1535-1537`) passes the whole
  `{schedule}` event wrapper into `handleDeleteInterval(id)`, which does `intervalStore[id]` — since
  `id` is actually an object, this coerces to the string `"[object Object]"` and never matches a
  real interval. Confirmed during the tui-calendar -> FullCalendar v6 migration (roadmap item 6)
  while mapping every consumer of the calendar's schedule/interval shape: every *working* delete
  path in the app (`PauseDetailModal`, `ActivityDetailsModal`, the detail-modal delete buttons)
  calls `handleDeleteInterval` directly with a plain id instead. `beforeDeleteSchedule` also has no
  real trigger in the app today — nothing in the UI fires it (tui-calendar only fired it from its
  own built-in delete-popup button, which the app explicitly disabled via `useDetailPopup: false`)
  — so this is dead *and* broken, with zero test coverage. Preserved as-is (not fixed) during the
  migration to keep that PR's blast radius to the calendar-engine swap only; fix is to pass a plain
  id through instead of the wrapper, whenever a real trigger for it is added.

## Orphaned code left in place after the TanStack migration (batch 4b, item 13)

Not deleted per this repo's standing policy on unused-looking code — logged instead:

- `frontend/components/utils/DateFilter.tsx`'s default export (`DateFilter`) has no importer
  anywhere in `frontend/`; every real caller (`HoursSheet.jsx`) uses the named `RangedSelect`
  export instead.
- `frontend/components/generalPayments/SubPaymentList.jsx` no longer reads its `minYear`/`maxYear`
  props (dropped along with the v6-only column `Filter` render props during the TanStack
  migration, since table-level `filterable={false}` already disabled them regardless). Its one
  caller, `DuePaymentList.jsx` (`:1163-1164`), still passes both — harmless, just now inert.
- `frontend/components/parameters/BaseParameters.module.css` (`.test { margin-top: 400px }`) is
  imported by nothing — found adjacent to `BaseParameters.tsx` during jsx-to-tsx batch 1, predates
  that conversion.
- `frontend/components/parameters/Plannings/SchoolAvailabilities.tsx`'s `setSeason` is declared
  (`const [season, setSeason] = useState(...)`) but never called anywhere in the file — `season`
  is set once at mount and never changes, so the `useEffect` that depends on it (the
  interval-fetch effect) can never re-fire after mount either. Preserved faithfully from the
  original `.jsx` during the batch-1 conversion (not a new behavior, just more visible now that
  the file is typed); not fixed here.

## `LegacyColumn` accessors must not close over mutable component state

TanStack caches each row's `accessor` result in `row._valuesCache`, keyed only on the `data` array's
*reference* — not on any other component state. A column whose `accessor` reads mutable state (e.g.
`accessor: (d) => this.state.selected.includes(d.id)`) will show a stale value until something else
happens to change `data`'s own reference; a `setState` that only touches the state the accessor
reads (not `data`) does not invalidate the cache. This bit three real columns during item 13 batch
4d part 1 (`UserList.jsx`, `courses/LessonList.jsx` (now `.tsx`), `generalPayments/
PaymentScheduleList.jsx` — a selection checkbox stayed visually unchecked after being clicked,
since only the selection state, not `data`, changed) and was fixed by having their `Cell` read
straight from `original` instead of the cached `value`. 8 other accessor-only columns (no custom
`Cell`, so they still render via TanStack's own default path, which does use the cache) exist
across `generalPayments/{DuePaymentList,PaymentList,SubPaymentList}.jsx`, `courses/LessonList.tsx`,
and `userPayments/{PaymentsList,DuePaymentsList}.jsx` — all currently read only
`this.props.*`/a closured `t`, never mutable state, so none is a live bug today. Keep this
invariant in mind before adding a new `LegacyColumn` accessor that reads component state: either
avoid it, or give that column its own `Cell` reading `original` directly instead of relying on the
cached accessor result.

## `react-toastify` 11 bump: minor visual drift, consciously accepted (not a bug)

`chore/bump-react-toastify` (4.5.2 -> 11.1.0) restores the pre-bump *colors*
(`theme="colored"`) and click-to-dismiss behavior (`closeOnClick`) via explicit props on
`Toaster.jsx`'s `<ToastContainer>`, and fixes the real layout regressions the version jump
introduced (bottom-center toasts rendering off-screen; text no longer centered — both in
`frontend/packs/application.scss`). What's deliberately left as-is: v11's toast box has a
larger `border-radius` (6px vs 1px), a different `box-shadow`, no longer clips overflow, and
the progress bar / close button markup changed shape (SVG icon vs a bold `✖` glyph). None of
this is functionally broken, just a minor "close but not pixel-identical" look versus the
pre-bump toasts. Not tracked for a fix.

## `propTypes` declarations were dead weight under React 19 (RESOLVED — 0 remaining)

React 19 removed `propTypes` validation entirely — declarations were ignored rather than
erroring, so nothing broke. All of them across `frontend/` (including the last remaining one,
`Planning.jsx`) have now been dropped — zero live `propTypes` declarations left in the codebase.
Logged for history, since a grep-for-removed-patterns audit wouldn't have surfaced this on its
own (under 19 `propTypes` is an ignore, not an error). Note this does NOT remove `prop-types`
from the bundle — `react-dropzone`, `react-modal`, `react-select`, `react-switch` and
`react-transition-group` all hard-depend on it, so the package stays regardless of what the app
itself declares.

Batch 1 (smallest 6, per `docs/Jsx-To-Tsx-Migration-Playbook.md`) converted: `common/ValidationErrorList.jsx`, `parameters/Plannings/TeacherAvailabilities.jsx`,
`userForm/ConsentDocItem.jsx`, `parameters/Plannings/SchoolAvailabilities.jsx`,
`parameters/BaseParameters.jsx`, `utils/ui/tabs.jsx` — now `.tsx`, `propTypes` dropped. Converting
`BaseParameters` (the only class in the batch) to a function component also forced
`parameters/{Community,Payments,Practice,Evaluations}/*Parameters.jsx` off `class X extends
BaseParameters` (JS can't extend a function) onto the same props-based pattern
`PlanningsParameters`/`ActivitiesParameters` already used. Remaining batches still pending.

Two intentional, user-visible restyles shipped as part of that conversion, not oversights:
`ConsentDocItem.tsx`'s checkbox (`Field`+`AlertCheckbox`) and yes/no (`AlertYesNoRadio`) cases were
both missing `alertType="info"` (every destructured use of `alertType` renders an
`alert-${alertType}` class; these rendered a bare `alert-undefined`) — found while typing the
conversion, since TypeScript inferred the untyped `AlertYesNoRadio`'s destructured params as
required. Fixed both to `alertType="info"`, matching `GDPR.jsx`/`NewsLetter.jsx`/`ImageRight.jsx`.
The same gap existed at a 4th call site, `userForm/CreateOrganizationModal.jsx`'s
`Field`+`AlertCheckbox` for `openInputTVA` — fixed alongside it. All 3 fixes turn an unstyled (or
bare-undefined-class) box into a blue Bootstrap `alert-info` box. `ConsentDocItem.test.tsx` now
asserts the `alert-info` class directly as a regression guard.

Batch 2 converted: `activityApplications/PersonChoice.jsx`, `PlanningListRooms.jsx`,
`PlanningListTeachers.jsx`, `RemoveComponent.jsx`, `planning/SelectLocation.jsx`,
`personalInfos/Roles.jsx` — now `.tsx`, `propTypes` dropped. `PlanningListRooms`/
`PlanningListTeachers` (`withTranslation("planning")`-wrapped classes) and `SelectLocation`
(constructor + `componentDidUpdate`) all moved to hooks; `SelectLocation`'s `options` state is a
`useState` lazy initializer (a function, not a call result, so `formatOptions` itself only runs
once too — React only invokes it on the very first render, matching the class's constructor-only
computation; a plain `useRef(formatOptions(...))` would still re-run `formatOptions` as wasted
work on every render, and a `useMemo` would incorrectly recompute the kept value on later prop
changes), and its `componentDidUpdate(prevProps)` reset became a `useEffect` with an explicit
prev-value ref check so it doesn't also fire on mount (a plain `useEffect([dep])` would, unlike
`componentDidUpdate`).

Found no real call site anywhere in `app/views` or `frontend/` for `PersonChoice.jsx`,
`PlanningListRooms.jsx`, or `planning/SelectLocation.jsx` (confirmed by grep across both trees,
beyond their own files/tests) — may be reachable only through a plugin's own (gem-side, not in
this repo) ERB views, which this repo's grep can't see. Converted and typed as given rather than
deleted, per this repo's "don't delete on 500 / looks dead" convention.

Dead code dropped during the batch 2 rewrite (confirmed by grep, not assumed):
`PlanningListRooms.jsx`'s unused `moment`/`PropTypes` imports; `PlanningListTeachers.jsx`'s
`durationToString` function (defined, never called -- it used `moment.isDuration`, nothing to do
with lodash) and, separately and unrelatedly, that same file's unused `lodash` import (zero `_.`
usage anywhere in the old file); `SelectLocation.jsx`'s `activities` prop (declared in
`propTypes`, never read); `personalInfos/Roles.jsx`'s `adhesions` field of the `user` prop's old
`PropTypes.shape` (declared, never read). Also fixed two propTypes/usage mismatches predating this
conversion: `RemoveComponent.jsx` used `additionalMessage` without ever declaring it in
`propTypes`; `SelectLocation.jsx` used `locations`/`mode` the same way — both
now in their respective `.tsx` prop interfaces.

**Real behavior fix, not a mechanical rewrite:** `SelectLocation.jsx`'s `formatOptions` had
`return acc.splice();` (zero arguments) on the "this room has no location" branch of its
`reduce`. Per spec, a 0-argument `splice()` call deletes nothing and returns `[]` — so that line
actually reset the whole accumulator to empty every time a location-less room was hit
mid-iteration, silently discarding every option already built up before it (only "fixed" by
coincidence when a later room happened to rebuild the same options afterward — order-dependent,
and genuinely broken whenever a location-less room came last). Found and fixed during this
conversion: changed to `acc.splice(0)` (one argument — `start`), which deletes *every* item in
`acc` and returns them, i.e. returns a copy of what `acc` held, correctly preserving it while
skipping the current element. `SelectLocation.test.tsx`'s room fixture deliberately keeps its
location-less room last, so this is covered by a real regression test (reverting to the original
`acc.splice()` makes `formatOptions`'s dedup test return `[]` instead of the expected two
options).

Batch 3 converted: `common/SelectMultiple.jsx`, `PayerPaymentTerms.jsx`,
`planning/CreateActivityModal.jsx`, `planning/RawPlanning.jsx`, `planning/SelectActivity.jsx`,
`planning/SimplePlanning.jsx`, `planning/TimeInterval.jsx`, `WrappedPayerPaymentTerms.jsx` — now
`.tsx`, `propTypes` dropped. All 6 class components moved to hooks; `PayerPaymentTerms.jsx` was
already functional and only needed typing. `SelectActivity`'s `componentDidUpdate` (resetting
`values` when `lastReinitialize` changes) became a `useEffect` with the same explicit
prev-value-ref guard as batch 2's `SelectLocation`, so it doesn't also fire on mount.
`SimplePlanning`'s `SimpleEvaluation` was a `React.PureComponent` -- wrapped in `React.memo`
instead of a plain function to keep its shallow-prop-comparison skip-render behavior. That only
actually works because the 2 callback props `memo` compares (`toggleModal`, `setQuestionnaire`)
are `useCallback`s with an empty dependency array in `SimplePlanning`, not plain function
declarations (caught by code-reviewer: an earlier version of this conversion used plain functions,
which `memo` would have seen as new on every `SimplePlanning` render, silently making the `memo`
wrapper inert).

**`WrappedPayerPaymentTerms` needed a `forwardRef`, not a plain function, and so did a fix to
`utils/ui/StepZilla.tsx`.** The wizard (`Wizard.jsx`) renders payment-terms as a StepZilla step
and calls its `isValidated()` to gate the "Next" button; StepZilla only attaches a ref to a step
whose component type satisfies `componentType.prototype instanceof React.Component` (an ES6-class
check). Converting `WrappedPayerPaymentTerms` to a plain function component would have made that
check silently false, StepZilla would stop attaching a ref at all, and `isValidated()` would never
fire again -- removing the payment-step validation gate from production with no error, just a
step that always "passes" via StepZilla's own no-ref-means-always-valid fallback. Fixed two ways
together: `WrappedPayerPaymentTerms` is now `forwardRef(...)` + `useImperativeHandle` exposing
`isValidated()`, and `StepZilla.tsx`'s ref-attachment check (`stepAcceptsRef`) was widened to also
recognize a `forwardRef`-wrapped component (checking its `$$typeof` against
`Symbol.for("react.forward_ref")`, not the `react-is` package, since that's only a transitive,
unpinned dependency here). Covered by a new regression test in `StepZilla.test.jsx`
(`ForwardRefValidatingStep`) mirroring the existing class-based `ValidatingStep` test, direct
ref-based `isValidated()` tests in `WrappedPayerPaymentTerms.test.tsx`, and (closing a coverage
gap code-reviewer flagged -- the first two prove each half in isolation, nothing tied them
together) an end-to-end `WrappedPayerPaymentTerms.test.tsx` test mounting it as a real `StepZilla`
step and driving the actual "Next" button, the same path `Wizard.jsx` uses.

**Real bug found, not a mechanical rewrite: `SelectMultiple.jsx`'s constructor never actually
deduplicated pre-selected features, which broke `allowSelectAll` on an existing room's
activities.** `_.remove(this.state.features, this.state.selectedFeatures)` was meant to drop every
already-selected feature from the list of choices still offered (the same intent as the
single-item `_.remove(this.state.features, newFeature)` a few lines down in `handleChange`, which
does work). But lodash's iteratee shorthand treats an *array* predicate as
`_.matchesProperty(value[0], value[1])`, not "remove every element present in this array" --
verified empirically (`_.remove(copy, selectedArray)` left `copy` completely unchanged).

This is harmless for a plain multi-select with pre-selected features and no `allowSelectAll`
(`userForm/Payers.jsx`, `activityRef/ActivityRefTeachers.jsx` both pass `isMulti` with no
`allowSelectAll` -- react-select's own option matching already keeps a selected feature from
being re-selectable from the menu regardless of whether this component's own `availableFeatures`
list still (wrongly) contains it, so nothing was actually duplicated or re-selectable there,
before or after this fix -- correcting an earlier, incorrect version of this note that named
these two as the affected callers). The real, live-reachable bug is
`app/views/rooms/edit.html.erb:47`'s `react_component("common/SelectMultiple", { isMulti: true,
allowSelectAll: true, features: @room.activity_refs.collect(&:id), ... })`: `selectAll()` builds
`[...selectedFeatures, ...availableFeatures]`, and since the already-selected activity refs were
never actually removed from `availableFeatures`, clicking "select all" on an existing room
produced duplicate chips and duplicate ids in the hidden `room[activity_refs]` form input. Fixed
to a plain `.filter(...)` exclusion, gated on `isMulti` (see the single-select note below).
`SelectMultiple.test.tsx` covers both: "every pre-selected feature (not just the first) is
dropped" is a regression guard for the dedup fix itself (reverting to the original lodash call
makes it fail), and "selectAll with pre-selected features produces no duplicate ids" exercises the
`allowSelectAll` path directly.

**Single-select must keep its pre-selected option visible, unlike multi-select.** The dedup fix
above was initially applied unconditionally (multi- and single-select alike), which broke
`app/views/rooms/edit.html.erb:13`/`rooms/new.html.erb:22`'s single-select location dropdown
(`isMulti: false`, `features: [@location_id]`, no `isClearable`): the pre-selected location was
excluded from `availableFeatures` on mount, so it vanished from the menu, and with no
`isClearable` there was no way back to it once another location was picked (confirmed by
code-reviewer, caught before merge). react-select's own `shouldHideSelectedOptions` default is
`isMulti` -- i.e. single-select is supposed to keep the selected option visible/reachable in the
list -- so the exclusion is now gated on `isMulti`, matching the symmetric `isMulti`-gated removal
already present in `handleChange`'s "select-option" branch. Covered by a
`SelectMultiple.test.tsx` test asserting the pre-selected option stays visible/selectable in
single-select mode.

Dead code dropped during the batch 3 rewrite (confirmed by grep, not assumed):
`SelectMultiple.jsx`'s unused `Field`/`AlertCheckbox`/`Input` imports (none of the 3 were ever
referenced in the render); `CreateActivityModal.jsx`'s `onSave` prop (declared `.isRequired` in
the old `propTypes`, never read anywhere in the file -- `Planning.jsx`'s real `onSave` pass-through
is simply ignored, same as before, and out of scope to touch here); a dead `this.state.payers`
write in `WrappedPayerPaymentTerms.jsx`'s old `handleChangePayers` (set, never read -- the real
state update happens one level up, in `PayerPaymentTerms`). Also fixed propTypes/usage mismatches
predating this conversion, all in the "declared but never used, or used but never declared"
direction: `RawPlanning.jsx` read `evaluations_level_refs` without ever declaring it;
`SelectActivity.jsx` read `rooms`/`mode`/`locations` the same way; `SimplePlanning.jsx` read
`day`/`selectedPlanning`/`currentPlanning`/`listTeachers`/`selectedName` the same way (its old
`propTypes` only covered `data`/`seasons`) -- all now in their respective `.tsx` prop interfaces.
Tightened `CreateActivityModal`'s `handleCloseAndOpenDetails` and `SelectActivity`'s `onChange`
from optional (no `.isRequired`) to required -- both are called unconditionally with no guard from
multiple call sites, so every real caller already supplies them.

**Real behavior fix in `SelectActivity.formatOptions`, not a mechanical rewrite (caught by
code-reviewer -- this one shipped without the writeup the `_.remove`/`SelectMultiple` fix got,
inconsistently with this batch's own stated policy).** Same bug pattern as batch 2's
`SelectLocation`: the original was `return acc.splice();` (zero-arg `splice()`) on the "this
room/teacher has no activity refs" branch of the `reduce` -- per spec, a 0-arg `splice()` call
deletes nothing and returns `[]`, so it reset the whole accumulator to empty every time an
element with no activity refs was hit mid-iteration, discarding every option already built up
before it (only "fixed" by coincidence when a later element happened to rebuild the same options
afterward). Changed to `return acc` (keep the accumulator, this element contributes nothing).
`SelectActivity.test.tsx`'s "a room with no activity refs at all does not wipe out options
already built from earlier rooms" test deliberately keeps that room last, so this is covered by a
real regression test (reverting to `acc.splice()` makes it return `[]` instead of the 2 expected
options).

**Inconsistent optional-chaining policy, caught by code-reviewer.** `RawPlanning.tsx`'s
`OptionItems` carries an explicit comment that this file's policy is "no new optional-chaining
guards added... rather than silently swallowing a shape the original code never defended against
either" -- but 3 spots initially violated that same policy within this batch:
`RawPlanning.tsx`'s `evaluationsLevelRefs.find(...)` result and `activity.room` (both originally
accessed with no guard, `.find(...).label`/`activity.room.label`), and `SimplePlanning.tsx`'s
`timeInterval.students.active`/`.options` (also originally unguarded). All 3 had picked up a `?.`
+ fallback during typing, turning a would-be crash into a silently-wrong empty/undefined value --
a bigger behavioral risk than keeping the original's "trust the data" crash for a shape that
should be structurally guaranteed. Reverted to `!` non-null assertions at all 3, matching the
stated policy and the original's actual behavior.
`RawPlanning.test.tsx`'s fixture had to be fixed alongside this: it omitted
`evaluation_level_ref_id` entirely instead of setting it to `null` (the shape the real payload
always sends, per the entry above), which the removed `?.` had been silently papering over --
the fixture now matches the real payload shape, and a new test exercises the
`evaluation_level_ref_id` branch set (not just the `null`/fallback one).

**`SimplePlanning.tsx`'s `SimpleTimeInterval` repeated the batch-2 ad-hoc-type mistake, caught by
code-reviewer.** It redeclared `id`/`start`/`end`/`kind`/`is_validated` instead of `extends
TimeInterval` (which `RawPlanning.tsx`, converted in the same batch, does correctly), and inlined
3 shapes that are already real entities in `entities.ts`: `activity_ref` -> `ActivityRef`, `room`
-> `Room`, `evaluation_level_ref` -> `EvaluationLevelRef`. Fixed to match the pattern the rest of
this batch already established. `SimplePlanning.test.tsx`'s fixtures needed the extra fields
`ActivityRef`/`Room` actually require (`is_work_group`, `activity_ref_kind_id`,
`activity_ref_kind`, `room.id`) that the old ad-hoc shapes didn't.

**Untyped-JS-boundary fixes needed to make `PayerPaymentTerms.tsx` compile, not behavior
changes:** `ToggleButtonGroup.jsx` (still untyped JS) had a JSDoc comment with one `@param` tag
per destructured prop field; TypeScript's allowJs JSDoc inference matched those tags positionally
against the function's one real (destructured-object) parameter and inferred it as plain `number`
(the first tag's type) instead of an object -- harmless until a `.tsx` file actually imported it
(this conversion was the first). Replaced the misleading per-field JSDoc with a plain comment, and
changed `maxSelected`'s "default via `||` in the function body" into a real destructuring default
(`{maxSelected = 1, ...}`) so TypeScript infers it as optional -- behaviorally identical except for
the already-unreachable `maxSelected === 0` edge case (no real caller passes `0`, confirmed by
grep). Also dropped `PayerPaymentTerms.tsx`'s `multiSelect={false}` prop to `ToggleButtonGroup`,
which never reads a `multiSelect` field at all (dead at the call site, same as before this batch).

`entities.ts` gained `User.identification_number` (real `users` table column + a real
strong-params/serialized field, `db/schema.rb`/`users_controller.rb`) and `Activity.room` (real
`has_one :room` association, `app/serializers/activity_serializer.rb`) -- both read by components
in this batch but missing from the shared entity before.

Correction to an earlier version of this entry (caught by code-reviewer before merge):
`RawPlanning.tsx`'s `activity.evaluation_level_ref_id` check was first flagged here as likely
dead code, reasoning from `ActivitySerializer`'s attribute list (which really doesn't include it).
That reasoning doesn't apply to this call site: `RawPlanning` isn't fed by `ActivitySerializer` at
all, it's fed by `PlanningController#get_intervals`'s `as_json(include: {...})` call
(`app/controllers/planning_controller.rb:258-292`), which -- with no `only`/`except` restricting
it -- emits every real `activities` column, `evaluation_level_ref_id` included (`null` when unset,
the real id otherwise). So the `!== null` check is genuinely reachable and correct as written, not
dead code -- the original flag was also self-refuting on its own terms (if the field really were
always `undefined`, the pre-conversion unguarded `.find(...).label` call would have crashed on
every validated activity, which it doesn't). Not added to `entities.ts`'s shared `Activity`
interface regardless, since that field genuinely isn't part of every `Activity` payload (just this
one raw-`as_json` endpoint) -- kept as a local cast in `RawPlanning.tsx` instead.

No real call site was found anywhere in `app/views` or `frontend/` for `planning/TimeInterval.jsx`
(confirmed by grep across both trees, beyond its own new test file) -- same situation as a few
batch-2 components. Converted and tested as given rather than deleted, per this repo's "don't
delete on 500 / looks dead" convention.

`Planning.jsx` (~1825 lines, the last file with a live `propTypes` declaration) was deliberately
**not** converted to TypeScript -- its `propTypes` import/declaration/assignment were just dropped.
Single class, ~40 interdependent instance methods, many `setState`-with-callback chains, only 4
existing test cases against that surface area: a full hooks rewrite was judged too risky for one
pass. `propTypes` is now gone from all of `frontend/` (0 remaining declarations), but `Planning.jsx`
itself is still a `.jsx` class component -- a real TypeScript conversion of it remains open, as a
separate, properly-scoped effort with its own test investment first.

## React 19 reports uncaught render errors more quietly than React 18

React 19 routes uncaught render errors to `window.reportError` and drops both the `"Warning: "`
prefix and the companion `"The above error occurred in the <X> component ... Consider adding an
error boundary"` message with its component stack. Measured on the `/plannings/all_rooms` crash
above: 4 console entries under React 18 (two of them duplicated by `invokeGuardedCallback`), 1
under React 19. The error is still printed, so a developer still sees it — but there is less to go
on, and this app has no error boundaries, no `window.onerror` and no Sentry, so nothing captures
the component stack that 18 used to print. Relevant when triaging a blank React island: check the
console carefully rather than expecting the old two-part output.

## Vitest: opening `DeleteItemModal`/`ItemFormModal` logs an unwrapped-`act()` warning (react-modal's deferred `afterOpen` setState)

`react-modal`'s `ModalPortal.open()` (`node_modules/react-modal/lib/components/ModalPortal.js:145-147`)
sets `isOpen` synchronously, then schedules a second `setState({afterOpen: true})` inside
`requestAnimationFrame(...)` — a macrotask that in jsdom fires after the test's own synchronous
`render()`/assertions have already run. Any test that mounts `DeleteItemModal`
(`frontend/components/common/baseDataTable/DeleteItemModal.jsx:30`, `isOpen` true at mount is
enough, no click needed) or its sibling `ItemFormModal` (`:34`, same shape) with the modal actually
open hits this once that rAF timer fires, logged as "An update to DeleteItemModal/ItemFormModal was
not wrapped in act(...)".

Confirmed with `vitest run --reporter=verbose` (the default reporter swallows passing-test console
output, which is why plain `yarn test` shows nothing) in every test of
`frontend/components/common/baseDataTable/DeleteItemModal.test.jsx` (all 7 — none of them give that
rAF tick a chance to flush, `waitFor`-using tests included, since the warning traces back to the
very first render/open, before any later `await`) and in
`frontend/components/common/baseDataTable/BaseDataTable.test.jsx`'s "modal titles interpolate..."
and "delete modal question falls back..." describe blocks, wherever a test clicks `create`/
`delete-<id>` to open one of these modals. Purely a console warning — no assertion is affected.

Not fixed here. Fix, if worth it: an extra `await act(async () => {})` (or
`await new Promise(requestAnimationFrame)`) right after opening, in each affected test.

## Vitest: `react-modal` "App element is not defined" warning on the same two shared modals, plus `PluginActivationModal`

Nothing calls `Modal.setAppElement(...)` globally — not in `frontend/packs/application.js`/any
entrypoint, nor in `vitest.setup.js`. The app's actual convention is per-modal `ariaHideApp={false}`
(37 call sites across `frontend/`, e.g. `userForm/UserForm.jsx:481`, `planning/Planning.jsx` x5,
`formules/EditFormule.jsx:702`). Three components instead call `Modal.setAppElement("body")`
themselves as a side effect: `plugins/Plugins.jsx:135` (inside `toggleActivation()`'s 500ms
`setTimeout`, not on mount), `planning/practice_planning/PracticePlanning.jsx:293`,
`parameters/ActivityApplications/ConsentDocumentsList.jsx:19`. `DeleteItemModal.jsx:30` and
`ItemFormModal.jsx:34` (`frontend/components/common/baseDataTable/`) do neither.

Confirmed with a full verbose `vitest run`: fires in exactly 5 of 152 test files (52 occurrences) —
`DeleteItemModal.test.jsx`, `BaseDataTable.test.jsx`, `ItemFormModal.test.jsx` (all three via the
two baseDataTable modals above), `PaymentsSummary.test.jsx` (renders `ItemFormModal` under the
alias `CreateCouponModal`), and `Plugins.test.jsx` (renders `PluginActivationModal` directly with
`isOpen={true}` — `:124-126`/`:145-147` — bypassing `Plugins.jsx`'s own `toggleActivation()`, the
only place that calls `setAppElement`). Not universal: the other ~147 files' modals already pass
`ariaHideApp={false}`.

Not fixed here. Fix: add `ariaHideApp={false}` to `DeleteItemModal`/`ItemFormModal`/
`PluginActivationModal` (consistent with the rest of the app), or call
`Modal.setAppElement(document.body)` once in `vitest.setup.js` for tests only.

## Vitest CI: intermittent `HTMLElement is not defined` from a leaked sweetalert2 timer

Seen failing PR #208's `vitest` check (unrelated pure-Ruby diff) with all 1700 tests passing but 1
"unhandled error": `focusPreviousActiveElement` (`node_modules/sweetalert2/dist/sweetalert2.all.js`)
fires from a `setTimeout` after `ActivityDetailsModal.test.jsx` has already torn down, referencing
`HTMLElement` after jsdom's `window` no longer exists — makes the whole `yarn vitest run` process
exit non-zero even though every test passed. Confirmed flaky, not deterministic: rerunning the exact
same job (`gh run rerun`) passed cleanly. Likely a sweetalert2 cleanup timer that isn't always
cancelled on unmount, racing against vitest's environment teardown depending on timing/test order.
Not fixed here — if a PR's `vitest` check fails with 0 actual test failures and this exact
`HTMLElement is not defined` error, rerun the job before investigating the PR's own diff. Fix, if
pursued: cancel sweetalert2's focus-restore timer on unmount in `ActivityDetailsModal.test.jsx` (or
whichever component mounts the modal), or stub/mock sweetalert2 in that test file so no real timer
is ever scheduled.

## `Planning.jsx`'s `handleRemoveStudent`/`handleRemoveOptionalStudent` have no live call site today

Found while investigating whether their `intervalStore`/`selectedIntervals` sync fix (see git
history) is reachable under `updateTimePreferences`/wizard mode. Both are passed down to
`ActivityDetailsModal` as `handleRemoveStudent`/`handleRemoveOptionalStudent` props
(`Planning.jsx:1740-1752`), which wraps them in its own same-named methods
(`ActivityDetailsModal.jsx:521-545`) — but `this.handleRemoveOptionalStudent` has zero call sites
anywhere in that file (not even commented out), and `this.handleRemoveStudent`'s only reference
(`:1535`) is inside a commented-out JSX block. So, as of this entry, there is no live button or UI
path anywhere that triggers either of Planning's handlers, in any mode. Not deleted per this
repo's don't-delete-on-looks-dead convention; logged so a future reader doesn't assume these are
exercised by real usage, and so nobody needs to re-derive this when reasoning about either
handler's behavior under a specific Planning mode.

## `ActivityDetailsModal.jsx`'s `editionMode` is dead code, not a live one-way switch

`handleEditionMode()` (`frontend/components/planning/ActivityDetailsModal.jsx:650`), the only
method that ever sets `this.state.editionMode = true`, has zero call sites anywhere in the file
or the rest of the repo -- not even commented-out JSX. The earlier framing of this as a one-way
switch worth a product call was wrong: nothing can enter edit mode today, so there's no UX gap to
resolve. Logged for awareness in case a future change wires up a real entry point; not deleted per
this repo's don't-delete-on-looks-dead convention.

## `Season.next` / `Season.current` can still crash a few rarely-reached, low-priority spots

`Season.next` (`app/models/season.rb`) itself is now nil-safe (`current&.next_season_id`), and
every real crash site among its ~20 call sites has been guarded (a redirect-with-alert or a safe
default, per call site -- see git history). One genuinely dead site was left unguarded:
`StudentEvaluationAnswers::ClearAnswers#execute`'s `Season.next.id` -- confirmed zero call sites
anywhere in the app, not fixed per this repo's don't-delete/don't-silently-fix-unreachable-code
convention, but worth fixing if this service is ever wired up to a real caller.

One separate, lower-priority gap found while auditing this, left as-is (not introduced by this
fix, and not actually about `Season.next`):
- `frontend/components/planning/Planning.jsx`'s constructor still assumes a non-null `season`
  prop (`this.props.season.holidays.length`) -- a frontend-side guard for "no current season" is
  still open if any caller ever passes a nil season through.

## Manual QA pass (2026-12-07) on a clean instance: new issues found

Found while exploring a freshly built `develop` instance end-to-end. Not yet fixed.

### A newly-added family link can show "No family link" instead of the edit form (investigated, not reproduced)

Re-investigated (2026-12-07 follow-up): the direction-swap theory below doesn't hold up and the bug
could not be reproduced. `User#family_link_with` (`app/models/user.rb:351-359`) matches
`fm.related_member.id == id` **or** `fm.user.id == id` — an OR across both directions — so it finds
the `FamilyMemberUser` row regardless of which way
`FamilyMemberUsers.addFamilyMemberWithConfirmation` (`app/services/family_member_users.rb`) swapped
`user_id`/`member_id`. Verified directly (request specs in `spec/requests/users_family_link_spec.rb`
plus ad-hoc `rails runner` checks, not kept) across: a brand-new non-attached member, a brand-new
`attach_to_user: true` member, linking a pre-existing user, `is_inverse: true` and `false` on
creation, an edit that toggles `is_inverse` (exercises the `initial_is_inverse != member[:is_inverse]`
re-swap branch, lines 94-97), and a pair with a stale opposite-direction row left over from a prior
season — `data[:fml]` was present in every case.

That last case did surface a real but separate smell worth a future look: re-adding the same two
users in a later season, in the opposite direction from a prior-season row, leaves **both** rows in
the table (`FamilyMemberUser.for_season_id`'s "latest per `(user_id, member_id)` ordered pair"
grouping treats `(A, B)` and `(B, A)` as unrelated pairs, so neither row ever gets superseded) — not
currently causing a visible display bug, but worth cleaning up if it starts to.

Possible remaining explanation, not checked here (out of backend scope): a frontend-only stale
reload. `HandleFamilyMember.jsx`'s `setTabToFamilyAndReload()` uses
`document.location.href.replace(/tab=[a-zA-Z]*&+/, "tab=family&")`, which requires a trailing `&`
after the current `tab=` param to match — on a URL where `tab` is the last/only query param, the
regex doesn't match and the reload silently lands back on the original tab/URL instead of
`?tab=family`. Not confirmed to produce this exact symptom; a `frontend-specialist` task if pursued.

### Native `<select>` elements render with no spacing around the dropdown arrow

E.g. the `schoolHolidaysZoneLabel` select on `/parameters/school` (`SchoolParameters.jsx:430-447`,
screenshotted with "guyane" selected): plain `<select className="form-control">` with no Bootstrap
`custom-select` class, so the native arrow sits flush against the right edge with no padding. Likely
affects every bare `<select className="form-control">` in the app (several more in this same file:
`:361`, `:404`), not just this one — a global CSS nit tied to the still-pending Bootstrap 4→5
migration rather than a one-off. (These line numbers drift easily — this file has had several rounds
of edits; verify with `grep -n "<select" SchoolParameters.jsx` before trusting them again.)

### A few smaller items

- Civility/title options (`frontend/components/userForm/GeneralInfos.jsx:12`, `genders = [{value:
  "F"}, {value: "M"}, {value: "A"}]` → Mrs/Mr/Other) have no "Ms" option — "Other" isn't the same
  thing. Observed specifically on `/inscriptions/new` showing only Mrs/Mr; worth checking whether the
  "Other" option is being suppressed somewhere on that specific flow, too.
- `/inscriptions/:id` (`app/views/activities_applications/show.html.erb`): the day, course family,
  schedule, and status fields render with different styling than the rest of the form's fields — a
  visual inconsistency, not yet narrowed down to a specific line.
## In-app Help Center content (PR #197): known gaps needing a human pass

The old Stonly-hosted KB content was recovered from web archives and rebuilt in-app at `/aide`
(`config/help_center/{fr,en,it}.yml`, `app/services/help_center.rb`).

Known gaps in the recovered content (left for a human pass):

- The source text references menu names that no longer match the app's current navigation (e.g.
  "menu Paiement", "menu Communauté") — the underlying features still exist, but under renamed/moved
  menu entries. Needs updating once someone maps the old names to the current nav.
- The "Ajouter des utilisateurs" article's steps are in a jumbled, not-quite-sequential order in the
  original source (Stonly's own content, not an extraction artifact) — needs reordering for a cleaner
  read.
- CSV column names in the "Importer plusieurs utilisateurs" step stay in French in all three locales
  (fr/en/it) deliberately — `app/services/users/csv_import_handler.rb` requires the exact French
  headers, so translating the example column names would make the instructions wrong, not just
  differently worded.
- The Help Center nav link is still admin-only (pre-existing, unrelated to PR #197), but the content
  itself covers topics relevant to students and teachers too (registration, payments, etc.) — worth a
  product decision on whether to show the link more broadly now that there's real content behind it.
- Three articles ("Premiers pas", "Ajouter un payeur" and "Ajouter un payeur à un élève") still show a
  "coming soon" placeholder — confirmed unrecoverable from any archive (Wayback Machine, Common Crawl,
  archive.today all checked, nothing exists for them anywhere) — these need to be written from
  scratch, not translated from a lost source. The Planning articles and the Paiement articles
  "Gérer les paiements d'un utilisateur", "Gérer les paiements des utilisateurs" and "Exporter les
  règlements (format CSV)" are no longer gaps: they were freshly written against the current
  Planning/Paiement code (they are new documentation, not recovered content, so they deserve a
  product/UX read-through like any new copy).

## SIRET/RNA strict validation doesn't cover French overseas territories

`SchoolParameters.jsx`'s `SIRET_RNA_PATTERNS`/`isSiretRnaCountry` only treat `FR`/`BE` as having a
real strict SIRET/RNA pattern (per the original SIRET/RNA product decision — see git history, PRs
#200/#203); every other `countryCode`, including France's own overseas territories (Martinique,
Guadeloupe, Réunion, etc. — which the holidays-zone fix now correctly treats as French for zone
purposes, since they use the same SIRET system as metropolitan France), falls back to the generic
freeform/relabeled validation instead of the strict 14-digit French SIRET pattern they actually use.
Pre-existing since PR #200, not something a later PR changed — surfaced by comparison while fixing
the holidays-zone country list. Fix, if pursued: extend `SIRET_RNA_PATTERNS` to also match on the
same country-code set the holidays-zone fix uses (`Holidays::SchoolHolidays::FRENCH_ZONE_COUNTRY_CODES`
backend-side, the mirrored JS `Set` frontend-side).

## `drb` default-gem removal warning (Ruby 3.4+)

CI prints: `drb.rb was loaded from the standard library, but will no longer be part of the default
gems starting from Ruby 3.4.0` — raised from inside `activesupport-6.1.7.10`'s test parallelization
code (`parallelization.rb:3`), which still implicitly depends on `drb`. Harmless on the current Ruby
(3.3.12) and doesn't fail anything, but will break once this app upgrades to Ruby 3.4+ unless `drb`
is added as an explicit dependency first. Fix, if pursued: add `gem "drb"` to the `Gemfile`.

## `PG::UndefinedTable` for `plugins` logged (not raised) during boot/test runs

`PluginInitJob#perform` calls `Elvis::PluginLoader.db_load`, which queries the `plugins` table; if
that table doesn't exist yet in the current environment (e.g. before migrations/schema load finish,
or a database that genuinely has no plugin system set up), it raises `PG::UndefinedTable: relation
"plugins" does not exist`. Already caught by this method's own `rescue StandardError` (logs `"Erreur
dans load_plugins"` plus the full error, swallows it) — not a crash, just alarming-looking noise in
CI/test logs. Not fixed here; if it ever needs quieting, check why the job runs before the `plugins`
table exists in that environment rather than just broadening the rescue further.

## Duplicate `:modal` key silently dropped in `show_for_conflict.html.erb`

`app/views/planning/show_for_conflict.html.erb`'s `react_component("planning/Planning", {...})` hash
literal sets `modal: true` on one line and `modal: false` a few lines later — Ruby warns ("key :modal
is duplicated and overwritten") and keeps only the last one, so the component always receives
`modal: false` regardless of the first value. Not confirmed which value was actually intended; needs
a look at `Planning.jsx`'s own use of the `modal` prop before deciding which one to drop.

## Formula pricing logic duplicated (and both copies re-query instead of using `includes`)

`app/helpers/payment_helper.rb` (added by the PaymentHelper formula-billing fix, PR #223) and
`app/controllers/payments_controller.rb#calculate_formula_price` (PR #196) both implement the same
"group by `[formule_id, user_id]`, pick the max `FormulePricing` price across the group's pricing
categories" logic almost verbatim, including the same explanatory comment. Both also call
`Formule.includes(:formule_pricings)` and then immediately re-scope with
`formula.formule_pricings.for_season_id(...).for_pricing_category_id(...)` — Rails association
scoping methods always issue a fresh query rather than using the preloaded/cached records, so the
`includes` in both places is wasted and a real N+1 reappears (one query per formula group, not the
single batched query `includes` was meant to provide). Not fixed in PR #223 since fixing only the
new copy would widen the duplication rather than close it. Fix, if pursued: extract the shared
grouping/pricing logic into one method (e.g. on `Formule` or a small service object) used by both
callers, and have it filter the preloaded `formule_pricings` in Ruby (`.select`/`.max_by` on the
already-loaded array) instead of re-scoping the association.

## Multi-payer family billing: two independent payers in the same family can double-bill a shared activity

`PayerPaymentTerms#uniqueness` only prevents the *same* `payer_id` from having two schedules for one
season (`PayerPaymentTerms.where(payer_id:, season_id:)`) — nothing stops two different,
`whole_family`-linked users (e.g. two co-parents, each `is_paying_for` their own schedule) from each
having their own `PayerPaymentTerms` for the same season. `PaymentHelper.generate_payer_payment_summary_data(user, season)`
bills every `whole_family` member's activities within whichever payer's run calls it — so if both
co-parents have their own `PayerPaymentTerms`, `SyncDuePaymentWithPayerTermsJob` can bill the same
shared family member's same activity twice: once via each parent's independent run. This risk
**already existed identically for formula-enrolled activities since PR #223** (merged, reviewed 5
rounds, never flagged there) — PR #224 (the family-billing-scope fix) extends the same whole-family
design to non-formula activities too, for consistency with the formula path, not introducing a new
class of bug. Needs a product-level decision (does this app actually support multiple independent
payers per family, or should `PayerPaymentTerms` creation itself prevent a second one once any
`whole_family`-linked user already has one for the season?) before a code fix makes sense — fixing
only the non-formula half (today's PR) without also addressing the formula half (PR #223) would be
inconsistent. Found during PR #224's review.

A second, lower-severity issue found in the same review, also pre-existing and now exercised per
family member instead of once: `PaymentHelper.generate_payer_payment_summary_data`'s
`desired_activities.find { |da| ... }` picks only the *first* matching `DesiredActivity` for a given
`(activity_id, user_id)` pair. `ActivityApplication` has no uniqueness constraint on
`(user_id, season_id, activity_ref_id)`, and a stopped application (`stopped_at` set) isn't
soft-deleted, so a user who stops and re-registers for the same activity in the same season can end
up with two live `ActivityApplication`s whose `desired_activities` both target the same `activity_id`
— `.find` silently picks whichever comes first, possibly the stale one. Fix, if pursued: either add
the missing uniqueness constraint at the source, or make the `.find` explicitly prefer the
non-stopped application.
