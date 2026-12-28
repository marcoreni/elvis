// i18n extraction test — i18n-06 "parameters" domain, lot E3.
//
// Covers the lot-E3 extraction of `frontend/components/editParameters/SchoolParameters.jsx`
// (the school legal/fiscal identity form — name/email/phone, address + holiday zones,
// SIRET/RCS/VAT). The component is a single fn component, now
// `const {t} = useTranslation("parameters")` as its first line, `import {useTranslation, Trans}
// from "react-i18next"`.
//
// 34 new keys under `parameters:editParameters.school.*`; `parameters.json` is 255 leaves this
// branch. It renders:
//   - 4 <h3> = editParameters.school.{schoolInfo,contacts,holidays,billing}Heading
//     (schoolInfoHeading has a trailing space; the a11y-name / DOM normalizer trims it).
//   - ~15 <label> = editParameters.school.*Label, several followed by a literal
//     `<span className="text-danger">*</span> :` required-marker (untranslated — left as-is).
//   - gated error <p> = editParameters.school.{nameRequired,emailRequired,phoneRequired,
//     streetRequired,cityRequired,postalCodeError,countryRequired,siretRnaError,siretRnaRequired,
//     businessRegistrationNumberRequired}.
//   - <option> = editParameters.school.{vatTaxable,vatExempt}; <small> = editParameters.school.optional.
//   - `siretRnaError` is INTERPOLATED — t("...siretRnaError", {country: getValues("countryCode")})
//     — and the same key feeds BOTH the `validateSiretRna` return value AND the <p> error text.
//   - the siretRna error <p> is gated on `errors.siretRna?.type`: "required" ->
//     siretRnaRequired (FR/BE) or businessRegistrationNumberRequired (other countries);
//     "validate" -> siretRnaError, only ever reachable for FR/BE (see §8 below).
//   - `academyLine` = t("...academyLine", {academy}); only rendered in the "zone not set by user"
//     branch.
//   - `activitiesNotVatLabel` is a <Trans i18nKey="...activitiesNotVatLabel" ns="parameters">
//     with a `<u>` wrap resolved through the indexed `<1>` marker (<u> is not in
//     react-i18next's default transKeepBasicHtmlNodesFor).
//   - swal on submit: {title: editParameters.school.loadingTitle} then, on fetch `.ok`,
//     {icon:"success", title: editParameters.school.saveSuccess}, else
//     {icon:"error", title: editParameters.school.genericError}.
//   - submit <input value={t("common:actions.save")}>.
//
// `ParametersChrome.test.jsx` (exact 255 total + {country,academy} in its resolve loop) and
// `EditParameters.test.jsx` (E2 editParameters.* floor + lock-step) already account for this
// lot and are intentionally left untouched.

import React from "react";
import { render, screen, fireEvent, waitFor } from "@testing-library/react";
import i18n from "../../i18n";
import fr from "../../locales/fr/parameters.json";
import en from "../../locales/en/parameters.json";

// --- sweetalert2: plain spy with a `.showLoading` no-op (onSubmit passes `didOpen: () =>
//     swal.showLoading()`). ------------------------------------------------------------------
vi.mock("sweetalert2", () => ({
    default: { showLoading: vi.fn(), fire: vi.fn(() => Promise.resolve({})) },
}));

// --- tools/api: chainable no-op stub (used by `onAddressChange`, not under test here). -------
vi.mock("../../tools/api", () => ({
    set: () => {
        const c = {};
        c.success = () => c;
        c.error = () => c;
        c.before = () => c;
        c.useLoading = () => c;
        c.get = () => c;
        c.post = () => c;
        c.put = () => c;
        c.del = () => c;
        return c;
    },
}));

// `../../tools/format` is NOT mocked: the real `validateEmail` matcher is exercised. It used to
// be wired as `register("email", { pattern: validateEmail })` — a function where RHF's `pattern:`
// needs a RegExp, so the format rule was silently dropped (see docs/KnownIssues.md). Fixed in
// `fix/wrong-property-refs` to `validate: value => !!validateEmail(value)`; section 6 below
// asserts the format check now actually blocks a malformed address on submit.

// --- components/utils: only `csrfToken` is imported by SchoolParameters. --------------------
vi.mock("../utils", () => ({ csrfToken: "test-csrf-token" }));

// --- DragAndDrop: prop-echoing stub (rendered for the Logo field; `textDisplayed` is a
//     threaded translation). ------------------------------------------------------------------
vi.mock("./DragAndDrop", () => ({
    default: (props) => (
        <div data-testid="drag-and-drop" data-text={props.textDisplayed} />
    ),
}));

import swal from "sweetalert2";
import SchoolParameters from "./SchoolParameters";

const tP = (lng) => i18n.getFixedT(lng, "parameters");
const tC = (lng) => i18n.getFixedT(lng, "common");
const norm = (s) => String(s).replace(/\s+/g, " ").trim();

// `<label>` has no ARIA role, and the required-marker labels carry a trailing
// `<span>*</span> :` so an exact `getByText` on the bare i18n value misses. Match on the
// label's normalised textContent instead: equal to the needle, or the needle followed by the
// (untranslated) marker punctuation / `<small>(optionnel)</small>`.
const hasLabel = (container, needle) => {
    const target = norm(needle);
    return [...container.querySelectorAll("label")].some((l) => {
        const txt = norm(l.textContent);
        return txt === target || txt.startsWith(target + " ");
    });
};

const baseProps = {
    school: {
        name: "Old School",
        email: "old@example.com",
        phone_number: "0102030405",
        siret_rna: "",
        rcs: "",
        entity_subject_to_vat: "true",
        activities_not_subject_to_vat: false,
        academy: "Paris",
        zone: "",
    },
    schoolAddress: {
        street_address: "1 rue X",
        city: "Paris",
        postcode: "75001",
        country: "FR",
    },
    countries: [
        ["France", "FR"],
        ["Belgique", "BE"],
    ],
    bankHolidaysZones: { m: "Métropole", g: "Guadeloupe" },
    bankHolidaysZone: "Métropole",
    zones: { a: "A", b: "B", c: "C" },
    zone_set_by_user: true,
    picture_url: "/logo.png",
    min_score_recaptcha: "0.5",
};

beforeEach(() => {
    global.fetch = vi
        .fn()
        .mockResolvedValue({ ok: true, json: () => Promise.resolve({}) });
});

afterEach(async () => {
    await i18n.changeLanguage("fr");
    vi.clearAllMocks();
});

// ============================================================================================
// 1. i18n layer — editParameters.school.* parity + resolution + the interpolated keys
// ============================================================================================
describe("editParameters.school.* — i18n layer", () => {
    // Phase 07 P0 (docs/I18n-Roadmap.md §P0): the editParameters.school.* key-set parity + count
    // pin, the "every key resolves" loop and the common:actions.save string-echo were pure
    // pipeline coverage — redundant with frontend/i18n/index.test.js's cross-namespace parity
    // guard and `bin/i18n-tasks health`. Removed. Kept: the {{country}} / {{academy}}
    // interpolation paths and the activitiesNotVatLabel <Trans> marker check.

    // `siretRnaError` is used at TWO call sites — the `validateSiretRna` return value and the
    // `<p className="text-danger">` — both `t("...siretRnaError", {country: getValues("countryCode")})`.
    // Reaching the `validate` call site through RHF is awkward; asserting the substitution at the
    // i18n layer covers both.
    test.each(["fr", "en"])(
        "siretRnaError interpolates {{country}} in %s",
        (lng) => {
            const v = tP(lng)("editParameters.school.siretRnaError", {
                country: "BE",
            });
            expect(v).toContain("BE");
            expect(v).not.toMatch(/\{[{}]/);
        }
    );

    test.each(["fr", "en"])(
        "academyLine interpolates {{academy}} in %s",
        (lng) => {
            const v = tP(lng)("editParameters.school.academyLine", {
                academy: "Paris",
            });
            expect(v).toContain("Paris");
            expect(v).not.toMatch(/\{[{}]/);
        }
    );

    test.each(["fr", "en"])(
        "activitiesNotVatLabel keeps the <Trans> <1></1> markers in the JSON in %s",
        (lng) => {
            const raw = (lng === "fr" ? fr : en).editParameters.school
                .activitiesNotVatLabel;
            expect(raw).toContain("<1>");
            expect(raw).toContain("</1>");
        }
    );

    // "common:actions.save resolves to Enregistrer / Save" removed (Phase 07 P0) — pure
    // string-echo; the submit button copy is asserted in the render section below.
});

// ============================================================================================
// 2. Render — headings, labels, options, submit button
// ============================================================================================
describe("SchoolParameters — translated render", () => {
    test.each(["fr", "en"])(
        "the 4 <h3> headings render translated in %s",
        async (lng) => {
            await i18n.changeLanguage(lng);
            render(<SchoolParameters {...baseProps} />);

            for (const key of [
                "schoolInfoHeading",
                "contactsHeading",
                "holidaysHeading",
                "billingHeading",
            ]) {
                expect(
                    screen.getByRole("heading", {
                        name: norm(tP(lng)(`editParameters.school.${key}`)),
                    })
                ).toBeInTheDocument();
            }
        }
    );

    test.each(["fr", "en"])(
        "a representative set of <label>s render translated in %s",
        async (lng) => {
            await i18n.changeLanguage(lng);
            const { container } = render(<SchoolParameters {...baseProps} />);

            for (const key of [
                "nameLabel",
                "emailLabel",
                "streetLabel",
                "cityLabel",
                "postalCodeLabel",
                "countryLabel",
                "bankHolidaysZoneLabel",
                "schoolHolidaysZoneLabel", // leading + trailing space — the one most likely to regress under a trim
                "siretRnaLabel",
                "rcsLabel",
                "vatLabel",
            ]) {
                expect(
                    hasLabel(container, tP(lng)(`editParameters.school.${key}`))
                ).toBe(true);
            }
        }
    );

    test.each(["fr", "en"])(
        "a blank required field renders its translated error <p> in %s",
        async (lng) => {
            await i18n.changeLanguage(lng);
            const { container } = render(
                <SchoolParameters
                    {...baseProps}
                    school={{ ...baseProps.school, name: "" }}
                />
            );

            fireEvent.submit(container.querySelector("form"));

            // the <p className="text-danger"> for `name` is `t("editParameters.school.nameRequired")`
            await screen.findByText(
                tP(lng)("editParameters.school.nameRequired")
            );
        }
    );

    test.each(["fr", "en"])(
        "the optional <small>, both VAT <option>s and the submit button render translated in %s",
        async (lng) => {
            await i18n.changeLanguage(lng);
            render(<SchoolParameters {...baseProps} />);

            expect(
                screen.getByText(tP(lng)("editParameters.school.optional"))
            ).toBeInTheDocument();
            expect(
                screen.getByRole("option", {
                    name: tP(lng)("editParameters.school.vatTaxable"),
                })
            ).toBeInTheDocument();
            expect(
                screen.getByRole("option", {
                    name: tP(lng)("editParameters.school.vatExempt"),
                })
            ).toBeInTheDocument();
            expect(
                screen.getByRole("button", { name: tC(lng)("actions.save") })
            ).toBeInTheDocument();
        }
    );

    test.each(["fr", "en"])(
        "threads the translated logoDropText into DragAndDrop in %s",
        async (lng) => {
            await i18n.changeLanguage(lng);
            render(<SchoolParameters {...baseProps} />);

            expect(screen.getByTestId("drag-and-drop")).toHaveAttribute(
                "data-text",
                tP(lng)("editParameters.school.logoDropText")
            );
        }
    );
});

// ============================================================================================
// 3. <Trans> VAT activities line — textContent + the interpolated <u> child
// ============================================================================================
describe("SchoolParameters — <Trans> activitiesNotVatLabel", () => {
    test.each([
        [
            "fr",
            "Les activités musicales ne sont pas assujetties à la TVA",
            "ne sont pas assujetties",
        ],
        ["en", "Music activities are not subject to VAT", "are not subject"],
    ])(
        "renders the <u>-wrapped fragment via the indexed <1> in %s",
        async (lng, full, underlined) => {
            await i18n.changeLanguage(lng);
            const { container } = render(<SchoolParameters {...baseProps} />);

            const label = container.querySelector(
                'label[for="activitiesNotSubjectToVat"]'
            );
            expect(label).toBeTruthy();
            expect(norm(label.textContent)).toBe(full);

            const u = label.querySelector("u");
            expect(u).toBeTruthy();
            expect(norm(u.textContent)).toBe(underlined);
        }
    );
});

// ============================================================================================
// 4. academyLine — the "zone not set by user" branch
// ============================================================================================
describe("SchoolParameters — academyLine (zone not set by user)", () => {
    // Branch gate (component): props.zone_set_by_user !== true && getValues("zone_set_by_user")
    // !== "true" && zone !== "" — where `zone` is `useState((props.school||{}).zone)`.
    const zoneProps = {
        ...baseProps,
        zone_set_by_user: false,
        school: { ...baseProps.school, zone: "B", academy: "Paris" },
    };

    test.each([
        ["fr", "(Académie : Paris)"],
        ["en", "(Academy: Paris)"],
    ])("renders the %s academy line", async (lng, expected) => {
        await i18n.changeLanguage(lng);
        render(<SchoolParameters {...zoneProps} />);

        expect(screen.getByText(expected)).toBeInTheDocument();
    });
});

describe("SchoolParameters — never-geocoded school (null zone/academy)", () => {
    test("renders the editable zone select, not the read-only academy line", async () => {
        await i18n.changeLanguage("fr");
        const { container } = render(
            <SchoolParameters
                {...baseProps}
                zone_set_by_user={false}
                school={{ ...baseProps.school, zone: null, academy: null }}
            />
        );

        expect(
            container.querySelector('select[name="zone"]')
        ).toBeInTheDocument();
        expect(screen.queryByText(/Académie/)).toBeNull();
    });
});

// ============================================================================================
// 5. submit -> swal paths (loadingTitle, then saveSuccess / genericError)
// ============================================================================================
describe("SchoolParameters — submit / swal", () => {
    // Fill every RHF-required field so `handleSubmit` actually invokes `onSubmit`.
    const fillRequired = (container) => {
        const set = (name, value) =>
            fireEvent.change(container.querySelector(`[name="${name}"]`), {
                target: { value },
            });
        set("name", "My School");
        set("email", "school@example.com");
        set("contactPhone", "0601020304");
        set("street", "1 rue de la Paix");
        set("city", "Paris");
        set("postalCode", "75001");
        set("siretRna", "12345678901234"); // 14 digits -> validateSiretRna() === true for FR
        // countryCode already defaults to "FR" (props.schoolAddress.country).
    };

    test.each(["fr", "en"])(
        "fetch .ok -> swal(loadingTitle) then swal(saveSuccess) in %s",
        async (lng) => {
            await i18n.changeLanguage(lng);
            global.fetch = vi.fn().mockResolvedValue({
                ok: true,
                json: () =>
                    Promise.resolve({ academy: "X", zone: "Y", picture: "z" }),
            });
            const { container } = render(<SchoolParameters {...baseProps} />);
            fillRequired(container);

            fireEvent.submit(container.querySelector("form"));

            await waitFor(() => expect(swal.fire).toHaveBeenCalledTimes(2));
            expect(swal.fire.mock.calls[0][0].title).toBe(tC(lng)("loading"));
            expect(swal.fire.mock.calls[1][0]).toMatchObject({
                icon: "success",
                title: tP(lng)("shared.saveCompleted"),
            });
        }
    );

    test.each(["fr", "en"])(
        "fetch !ok -> swal(loadingTitle) then swal(genericError) in %s",
        async (lng) => {
            await i18n.changeLanguage(lng);
            global.fetch = vi.fn().mockResolvedValue({ ok: false });
            const { container } = render(<SchoolParameters {...baseProps} />);
            fillRequired(container);

            fireEvent.submit(container.querySelector("form"));

            await waitFor(() => expect(swal.fire).toHaveBeenCalledTimes(2));
            expect(swal.fire.mock.calls[0][0].title).toBe(tC(lng)("loading"));
            expect(swal.fire.mock.calls[1][0]).toMatchObject({
                icon: "error",
                title: tP(lng)("shared.genericErrorShort"),
            });
        }
    );
});

// ============================================================================================
// 6. Email format validation — `validate: value => !!validateEmail(value)` (fix/wrong-property-refs)
//    Pre-fix this was `pattern: validateEmail` (a function, silently dropped by RHF), so a
//    malformed-but-non-empty address sailed past client validation straight into onSubmit.
// ============================================================================================
describe("SchoolParameters — email format validation", () => {
    const fillOtherRequired = (container) => {
        const set = (name, value) =>
            fireEvent.change(container.querySelector(`[name="${name}"]`), {
                target: { value },
            });
        set("name", "My School");
        set("contactPhone", "0601020304");
        set("street", "1 rue de la Paix");
        set("city", "Paris");
        set("postalCode", "75001");
        set("siretRna", "12345678901234");
    };

    test.each(["fr", "en"])(
        "a malformed non-empty email renders the emailInvalid <p> (not emailRequired) and blocks onSubmit in %s",
        async (lng) => {
            await i18n.changeLanguage(lng);
            const { container } = render(<SchoolParameters {...baseProps} />);
            fillOtherRequired(container);
            fireEvent.change(container.querySelector('[name="email"]'), {
                target: { value: "not-an-email" },
            });

            fireEvent.submit(container.querySelector("form"));

            await screen.findByText(
                tP(lng)("editParameters.school.emailInvalid")
            );
            expect(
                screen.queryByText(
                    tP(lng)("editParameters.school.emailRequired")
                )
            ).not.toBeInTheDocument();
            // handleSubmit must NOT have reached onSubmit -> no loading swal
            expect(swal.fire).not.toHaveBeenCalled();
        }
    );

    test.each(["fr", "en"])(
        "an empty email renders the emailRequired <p> (not emailInvalid) and blocks onSubmit in %s",
        async (lng) => {
            await i18n.changeLanguage(lng);
            const { container } = render(<SchoolParameters {...baseProps} />);
            fillOtherRequired(container);
            fireEvent.change(container.querySelector('[name="email"]'), {
                target: { value: "" },
            });

            fireEvent.submit(container.querySelector("form"));

            await screen.findByText(
                tP(lng)("editParameters.school.emailRequired")
            );
            expect(
                screen.queryByText(
                    tP(lng)("editParameters.school.emailInvalid")
                )
            ).not.toBeInTheDocument();
            expect(swal.fire).not.toHaveBeenCalled();
        }
    );

    test("a well-formed email passes validation and onSubmit fires", async () => {
        await i18n.changeLanguage("fr");
        global.fetch = vi
            .fn()
            .mockResolvedValue({ ok: true, json: () => Promise.resolve({}) });
        const { container } = render(<SchoolParameters {...baseProps} />);
        fillOtherRequired(container);
        fireEvent.change(container.querySelector('[name="email"]'), {
            target: { value: "valid@example.com" },
        });

        fireEvent.submit(container.querySelector("form"));

        await waitFor(() => expect(swal.fire).toHaveBeenCalled());
        expect(swal.fire.mock.calls[0][0].title).toBe(tC("fr")("loading"));
        expect(
            screen.queryByText(tP("fr")("editParameters.school.emailRequired"))
        ).not.toBeInTheDocument();
    });
});

// ============================================================================================
// 7. Phone format validation — mirrors section 6. Pre-fix, the <p> only checked the generic
//    truthy `errors.contactPhone`, so a malformed-but-non-empty number rendered `phoneRequired`
//    instead of a distinct "invalid format" message (RHF sets `.type === "pattern"`, not
//    "required", when only the `pattern` rule fails). See docs/KnownIssues.md (now removed).
// ============================================================================================
describe("SchoolParameters — phone format validation", () => {
    const fillOtherRequired = (container) => {
        const set = (name, value) =>
            fireEvent.change(container.querySelector(`[name="${name}"]`), {
                target: { value },
            });
        set("name", "My School");
        set("email", "school@example.com");
        set("street", "1 rue de la Paix");
        set("city", "Paris");
        set("postalCode", "75001");
        set("siretRna", "12345678901234");
    };

    test.each(["fr", "en"])(
        "a malformed non-empty phone renders the phoneInvalid <p> (not phoneRequired) and blocks onSubmit in %s",
        async (lng) => {
            await i18n.changeLanguage(lng);
            const { container } = render(<SchoolParameters {...baseProps} />);
            fillOtherRequired(container);
            fireEvent.change(container.querySelector('[name="contactPhone"]'), {
                target: { value: "not-a-phone" },
            });

            fireEvent.submit(container.querySelector("form"));

            await screen.findByText(
                tP(lng)("editParameters.school.phoneInvalid")
            );
            expect(
                screen.queryByText(
                    tP(lng)("editParameters.school.phoneRequired")
                )
            ).not.toBeInTheDocument();
            // handleSubmit must NOT have reached onSubmit -> no loading swal
            expect(swal.fire).not.toHaveBeenCalled();
        }
    );

    test.each(["fr", "en"])(
        "an empty phone renders the phoneRequired <p> (not phoneInvalid) and blocks onSubmit in %s",
        async (lng) => {
            await i18n.changeLanguage(lng);
            const { container } = render(<SchoolParameters {...baseProps} />);
            fillOtherRequired(container);
            fireEvent.change(container.querySelector('[name="contactPhone"]'), {
                target: { value: "" },
            });

            fireEvent.submit(container.querySelector("form"));

            await screen.findByText(
                tP(lng)("editParameters.school.phoneRequired")
            );
            expect(
                screen.queryByText(
                    tP(lng)("editParameters.school.phoneInvalid")
                )
            ).not.toBeInTheDocument();
            expect(swal.fire).not.toHaveBeenCalled();
        }
    );

    test("a well-formed phone passes validation and onSubmit fires", async () => {
        await i18n.changeLanguage("fr");
        global.fetch = vi
            .fn()
            .mockResolvedValue({ ok: true, json: () => Promise.resolve({}) });
        const { container } = render(<SchoolParameters {...baseProps} />);
        fillOtherRequired(container);
        fireEvent.change(container.querySelector('[name="contactPhone"]'), {
            target: { value: "0601020304" },
        });

        fireEvent.submit(container.querySelector("form"));

        await waitFor(() => expect(swal.fire).toHaveBeenCalled());
        expect(swal.fire.mock.calls[0][0].title).toBe(tC("fr")("loading"));
        expect(
            screen.queryByText(tP("fr")("editParameters.school.phoneRequired"))
        ).not.toBeInTheDocument();
    });
});

// ============================================================================================
// 8. siretRna — isSiretRnaCountry gate (fix/siret-rna-non-fr-be): FR/BE still enforce the strict
//    pattern; any other country accepts freeform text with no pattern error, but required-ness
//    is unchanged everywhere. The label also switches between siretRnaLabel and the new generic
//    businessRegistrationNumberLabel based on countryCode.
//
//    fix/siret-rna-required-error: the error <p> used to be gated on
//    `isSiretRnaCountry(...) && ...`, independent of the `required: true` left on the field, so
//    an empty submission for a non-FR/BE country set `errors.siretRna` with no visible message
//    (silent failure). The <p> now branches on `errors.siretRna?.type`: "required" renders
//    siretRnaRequired (FR/BE) or businessRegistrationNumberRequired (elsewhere); "validate"
//    (only reachable for FR/BE, since validateSiretRna short-circuits to `true` elsewhere) still
//    renders siretRnaError.
// ============================================================================================
describe("SchoolParameters — siretRna country-gated validation", () => {
    const countriesWithIT = [...baseProps.countries, ["Italie", "IT"]];

    const fillOtherRequired = (container) => {
        const set = (name, value) =>
            fireEvent.change(container.querySelector(`[name="${name}"]`), {
                target: { value },
            });
        set("name", "My School");
        set("email", "school@example.com");
        set("contactPhone", "0601020304");
        set("street", "1 rue de la Paix");
        set("city", "Paris");
        set("postalCode", "75001");
    };

    test.each(["fr", "en"])(
        "FR: an invalid non-14-digit siretRna renders the translated siretRnaError (country=FR) and blocks onSubmit in %s",
        async (lng) => {
            await i18n.changeLanguage(lng);
            const { container } = render(<SchoolParameters {...baseProps} />);
            fillOtherRequired(container);
            fireEvent.change(container.querySelector('[name="siretRna"]'), {
                target: { value: "not-a-siret" },
            });

            fireEvent.submit(container.querySelector("form"));

            await screen.findByText(
                tP(lng)("editParameters.school.siretRnaError", {
                    country: "FR",
                })
            );
            expect(swal.fire).not.toHaveBeenCalled();
        }
    );

    test("IT: any non-empty freeform siretRna is accepted, renders no siretRnaError, and onSubmit fires", async () => {
        await i18n.changeLanguage("fr");
        const { container } = render(
            <SchoolParameters
                {...baseProps}
                countries={countriesWithIT}
                schoolAddress={{ ...baseProps.schoolAddress, country: "IT" }}
            />
        );
        fillOtherRequired(container);
        fireEvent.change(container.querySelector('[name="siretRna"]'), {
            target: { value: "not-a-siret-at-all" },
        });

        fireEvent.submit(container.querySelector("form"));

        await waitFor(() => expect(swal.fire).toHaveBeenCalled());
        expect(
            screen.queryByText(
                tP("fr")("editParameters.school.siretRnaError", {
                    country: "IT",
                })
            )
        ).not.toBeInTheDocument();
    });

    test.each(["fr", "en"])(
        "IT: an empty siretRna still blocks onSubmit (required unchanged) and renders businessRegistrationNumberRequired, not siretRnaError, in %s",
        async (lng) => {
            await i18n.changeLanguage(lng);
            const { container } = render(
                <SchoolParameters
                    {...baseProps}
                    countries={countriesWithIT}
                    schoolAddress={{
                        ...baseProps.schoolAddress,
                        country: "IT",
                    }}
                />
            );
            fillOtherRequired(container);
            fireEvent.change(container.querySelector('[name="siretRna"]'), {
                target: { value: "" },
            });

            fireEvent.submit(container.querySelector("form"));

            await screen.findByText(
                tP(lng)(
                    "editParameters.school.businessRegistrationNumberRequired"
                )
            );
            expect(
                screen.queryByText(
                    tP(lng)("editParameters.school.siretRnaError", {
                        country: "IT",
                    })
                )
            ).not.toBeInTheDocument();
            // required-ness still blocks submit: no loading swal fired.
            expect(swal.fire).not.toHaveBeenCalled();
        }
    );

    test.each(["fr", "en"])(
        "FR: an empty siretRna renders siretRnaRequired (not siretRnaError) and blocks onSubmit in %s",
        async (lng) => {
            await i18n.changeLanguage(lng);
            const { container } = render(<SchoolParameters {...baseProps} />);
            fillOtherRequired(container);
            fireEvent.change(container.querySelector('[name="siretRna"]'), {
                target: { value: "" },
            });

            fireEvent.submit(container.querySelector("form"));

            await screen.findByText(
                tP(lng)("editParameters.school.siretRnaRequired")
            );
            expect(
                screen.queryByText(
                    tP(lng)("editParameters.school.siretRnaError", {
                        country: "FR",
                    })
                )
            ).not.toBeInTheDocument();
            expect(swal.fire).not.toHaveBeenCalled();
        }
    );

    test.each(["fr", "en"])(
        "IT: the label shows businessRegistrationNumberLabel (not siretRnaLabel) in %s",
        async (lng) => {
            await i18n.changeLanguage(lng);
            const { container } = render(
                <SchoolParameters
                    {...baseProps}
                    countries={countriesWithIT}
                    schoolAddress={{
                        ...baseProps.schoolAddress,
                        country: "IT",
                    }}
                />
            );

            expect(
                hasLabel(
                    container,
                    tP(lng)(
                        "editParameters.school.businessRegistrationNumberLabel"
                    )
                )
            ).toBe(true);
            expect(
                hasLabel(
                    container,
                    tP(lng)("editParameters.school.siretRnaLabel")
                )
            ).toBe(false);
        }
    );

    test("changing the country <select> to IT after initial render (FR default) updates the label live to businessRegistrationNumberLabel", async () => {
        await i18n.changeLanguage("fr");
        const { container } = render(
            <SchoolParameters {...baseProps} countries={countriesWithIT} />
        );

        // Initial render: FR default -> siretRnaLabel shown.
        expect(
            hasLabel(container, tP("fr")("editParameters.school.siretRnaLabel"))
        ).toBe(true);

        fireEvent.change(container.querySelector('[name="countryCode"]'), {
            target: { value: "IT" },
        });

        expect(
            hasLabel(
                container,
                tP("fr")(
                    "editParameters.school.businessRegistrationNumberLabel"
                )
            )
        ).toBe(true);
        expect(
            hasLabel(container, tP("fr")("editParameters.school.siretRnaLabel"))
        ).toBe(false);
    });
});

// ============================================================================================
// 9. Holidays-zone selects (bankHolidaysZone / zone) — FR-only (fix/holidays-zone-hide-outside-fr).
//
//    Unlike the SIRET/RNA country gate above, BE gets NO exception here: French académie
//    zones (A/B/C, incl. overseas territories) and French bank-holiday zones don't map to
//    Belgium's own system, so both selects — and the "Vacances et jours fériés" <h3> heading
//    above them — only render when countryCode === "FR".
// ============================================================================================
describe("SchoolParameters — holidays-zone selects are FR-only", () => {
    const countriesWithIT = [...baseProps.countries, ["Italie", "IT"]];

    test("both holidays-zone selects and the heading render for country FR", async () => {
        await i18n.changeLanguage("fr");
        const { container } = render(<SchoolParameters {...baseProps} />);

        expect(
            screen.getByRole("heading", {
                name: tP("fr")("editParameters.school.holidaysHeading"),
            })
        ).toBeInTheDocument();
        expect(
            hasLabel(
                container,
                tP("fr")("editParameters.school.bankHolidaysZoneLabel")
            )
        ).toBe(true);
        expect(
            hasLabel(
                container,
                tP("fr")("editParameters.school.schoolHolidaysZoneLabel")
            )
        ).toBe(true);
    });

    test.each([
        ["MQ", "Martinique"],
        ["GP", "Guadeloupe"],
    ])(
        "both holidays-zone selects and the heading still render for overseas territory %s",
        async (code, name) => {
            await i18n.changeLanguage("fr");
            const { container } = render(
                <SchoolParameters
                    {...baseProps}
                    countries={[...baseProps.countries, [name, code]]}
                    schoolAddress={{
                        ...baseProps.schoolAddress,
                        country: code,
                    }}
                />
            );

            expect(
                screen.getByRole("heading", {
                    name: tP("fr")("editParameters.school.holidaysHeading"),
                })
            ).toBeInTheDocument();
            expect(
                hasLabel(
                    container,
                    tP("fr")("editParameters.school.bankHolidaysZoneLabel")
                )
            ).toBe(true);
            expect(
                hasLabel(
                    container,
                    tP("fr")("editParameters.school.schoolHolidaysZoneLabel")
                )
            ).toBe(true);
        }
    );

    test.each([
        ["BE", baseProps.countries],
        ["IT", countriesWithIT],
    ])(
        "neither holidays-zone select nor the heading render for country %s",
        async (country, countries) => {
            await i18n.changeLanguage("fr");
            const { container } = render(
                <SchoolParameters
                    {...baseProps}
                    countries={countries}
                    schoolAddress={{ ...baseProps.schoolAddress, country }}
                />
            );

            expect(
                screen.queryByRole("heading", {
                    name: tP("fr")("editParameters.school.holidaysHeading"),
                })
            ).not.toBeInTheDocument();
            expect(
                hasLabel(
                    container,
                    tP("fr")("editParameters.school.bankHolidaysZoneLabel")
                )
            ).toBe(false);
            expect(
                hasLabel(
                    container,
                    tP("fr")("editParameters.school.schoolHolidaysZoneLabel")
                )
            ).toBe(false);
        }
    );

    test("switching the country <select> live from FR to BE hides both selects without remounting, and back to FR shows them again", async () => {
        await i18n.changeLanguage("fr");
        const { container } = render(<SchoolParameters {...baseProps} />);

        expect(
            hasLabel(
                container,
                tP("fr")("editParameters.school.bankHolidaysZoneLabel")
            )
        ).toBe(true);

        fireEvent.change(container.querySelector('[name="countryCode"]'), {
            target: { value: "BE" },
        });

        expect(
            hasLabel(
                container,
                tP("fr")("editParameters.school.bankHolidaysZoneLabel")
            )
        ).toBe(false);
        expect(
            hasLabel(
                container,
                tP("fr")("editParameters.school.schoolHolidaysZoneLabel")
            )
        ).toBe(false);

        fireEvent.change(container.querySelector('[name="countryCode"]'), {
            target: { value: "FR" },
        });

        expect(
            hasLabel(
                container,
                tP("fr")("editParameters.school.bankHolidaysZoneLabel")
            )
        ).toBe(true);
    });

    test('submitting with country BE does not send the literal string "undefined" for bankHolidaysZone or zone', async () => {
        await i18n.changeLanguage("fr");
        global.fetch = vi
            .fn()
            .mockResolvedValue({ ok: true, json: () => Promise.resolve({}) });
        const { container } = render(
            <SchoolParameters
                {...baseProps}
                schoolAddress={{ ...baseProps.schoolAddress, country: "BE" }}
            />
        );

        const set = (name, value) =>
            fireEvent.change(container.querySelector(`[name="${name}"]`), {
                target: { value },
            });
        set("name", "My School");
        set("email", "school@example.com");
        set("contactPhone", "0601020304");
        set("street", "1 rue de la Paix");
        set("city", "Paris");
        set("postalCode", "75001");
        set("siretRna", "1234567890"); // 10 digits -> valid BE SIRET/RNA pattern

        fireEvent.submit(container.querySelector("form"));

        await waitFor(() => expect(global.fetch).toHaveBeenCalled());
        const body = global.fetch.mock.calls[0][1].body;
        expect(body.get("bankHolidaysZone")).toBe("");
        expect(body.get("zone")).toBe("");
        expect(body.get("academy")).toBe("");
        expect(body.get("zone_set_by_user")).toBe("false");
    });

    // Round-3 regression: the success handler used to adopt the blank request echo, zeroing the
    // stored zone; switching back to a French-zone country then showed the editable select.
    // Backend now returns the persisted zone/academy (string, or null if never set).
    describe("zone state across a non-French-zone save", () => {
        const submitAs = async (container, json) => {
            global.fetch = vi.fn().mockResolvedValue({
                ok: true,
                json: () => Promise.resolve(json),
            });
            const set = (name, value) =>
                fireEvent.change(container.querySelector(`[name="${name}"]`), {
                    target: { value },
                });
            set("name", "My School");
            set("email", "school@example.com");
            set("contactPhone", "0601020304");
            set("street", "1 rue de la Paix");
            set("city", "Paris");
            set("postalCode", "75001");
            set("siretRna", "1234567890");
            fireEvent.submit(container.querySelector("form"));
            await waitFor(() => expect(swal.fire).toHaveBeenCalledTimes(2));
        };

        test("a stored zone returned after a BE save still shows the already-set display after switching back to FR", async () => {
            await i18n.changeLanguage("fr");
            const { container } = render(
                <SchoolParameters
                    {...baseProps}
                    zone_set_by_user={false}
                    schoolAddress={{
                        ...baseProps.schoolAddress,
                        country: "BE",
                    }}
                    school={{
                        ...baseProps.school,
                        zone: "B",
                        academy: "Paris",
                    }}
                />
            );

            await submitAs(container, {
                zone: "B",
                academy: "Paris",
                picture: "z",
            });
            fireEvent.change(container.querySelector('[name="countryCode"]'), {
                target: { value: "FR" },
            });

            expect(screen.getByText("(Académie : Paris)")).toBeInTheDocument();
            expect(container.querySelector('select[name="zone"]')).toBeNull();
        });

        test("a null zone (never set) returned after a BE save shows the editable select after switching back to FR", async () => {
            await i18n.changeLanguage("fr");
            const { container } = render(
                <SchoolParameters
                    {...baseProps}
                    zone_set_by_user={false}
                    schoolAddress={{
                        ...baseProps.schoolAddress,
                        country: "BE",
                    }}
                    school={{ ...baseProps.school, zone: "", academy: "" }}
                />
            );

            await submitAs(container, {
                zone: null,
                academy: null,
                picture: "z",
            });
            fireEvent.change(container.querySelector('[name="countryCode"]'), {
                target: { value: "FR" },
            });

            expect(
                container.querySelector('select[name="zone"]')
            ).toBeInTheDocument();
        });
    });
});

// ============================================================================================
// 10. Country <select> onChange keeps react-hook-form's value live (regression).
//
//    The select used to spread {...register("countryCode", {required: true})} and then
//    override its `onChange` with a plain prop — a plain-object-spread key overwrite that
//    discarded register's own onChange entirely (RHF attaches no separate native listener; its
//    value-tracking depends solely on whichever onChange function ends up wired to the
//    element). `setCountryCode`/`addressChange()` still ran (they're not driven by RHF), so the
//    `countryCode` React state and anything rendered off it (labels, the holidays-zone section,
//    SIRET/RNA validation) updated correctly — masking the bug — but RHF's own tracked value
//    for `countryCode` stayed stale, so `data.countryCode` at submit time (and any
//    `getValues("countryCode")` read before the next native change event) reflected the OLD
//    country. Fixed by calling register's onChange first, then the custom side effects.
// ============================================================================================
describe("SchoolParameters — country <select> onChange keeps RHF's value live", () => {
    test("switching the country <select> from FR to BE and submitting sends the NEW country, not the stale one", async () => {
        await i18n.changeLanguage("fr");
        global.fetch = vi
            .fn()
            .mockResolvedValue({ ok: true, json: () => Promise.resolve({}) });
        const { container } = render(<SchoolParameters {...baseProps} />);

        const set = (name, value) =>
            fireEvent.change(container.querySelector(`[name="${name}"]`), {
                target: { value },
            });
        set("name", "My School");
        set("email", "school@example.com");
        set("contactPhone", "0601020304");
        set("street", "1 rue de la Paix");
        set("city", "Paris");
        set("postalCode", "75001");

        fireEvent.change(container.querySelector('[name="countryCode"]'), {
            target: { value: "BE" },
        });
        set("siretRna", "1234567890"); // 10 digits -> valid BE SIRET/RNA pattern

        fireEvent.submit(container.querySelector("form"));

        await waitFor(() => expect(global.fetch).toHaveBeenCalled());
        const body = global.fetch.mock.calls[0][1].body;
        expect(body.get("countryCode")).toBe("BE");
    });
});

describe("SchoolParameters — manually picked holidays zone is saved", () => {
    test("picking a different zone and submitting sends the NEW zone, not the stale one", async () => {
        await i18n.changeLanguage("fr");
        global.fetch = vi
            .fn()
            .mockResolvedValue({ ok: true, json: () => Promise.resolve({}) });
        const { container } = render(
            <SchoolParameters
                {...baseProps}
                zone_set_by_user={true}
                school={{ ...baseProps.school, zone: "A", academy: "Paris" }}
            />
        );

        const set = (name, value) =>
            fireEvent.change(container.querySelector(`[name="${name}"]`), {
                target: { value },
            });
        set("name", "My School");
        set("email", "school@example.com");
        set("contactPhone", "0601020304");
        set("street", "1 rue de la Paix");
        set("city", "Paris");
        set("postalCode", "75001");
        set("siretRna", "12345678901234");
        set("zone", "C");

        fireEvent.submit(container.querySelector("form"));

        await waitFor(() => expect(global.fetch).toHaveBeenCalled());
        const body = global.fetch.mock.calls[0][1].body;
        expect(body.get("zone")).toBe("C");
        expect(body.get("zone_set_by_user")).toBe("true");
    });
});
