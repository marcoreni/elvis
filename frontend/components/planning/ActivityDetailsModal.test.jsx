// Component tests for the i18n extraction on ActivityDetailsModal.jsx (planning lot 5).
//
// The default export `ActivityDetailsModal` is a ~2000-line class that mounts TabbedComponent,
// the withSave HOC, YearlyCalendar and AttendanceControl (from ../PresenceSheet) — none of which
// render cleanly in jsdom. The pieces that actually carry the extracted copy were exported as
// standalone function components for this purpose, so they are exercised directly here.
//
// Language switching goes through the frontend/i18n singleton (useTranslation("planning")); no
// I18nextProvider is needed. Each component is rendered in both fr and en and asserted against
// the real translated copy.

import React from "react";
import { render, screen, fireEvent, waitFor } from "@testing-library/react";
import moment from "moment";
import i18n from "../../i18n";

import {
    TimeSelection,
    LocationSelection,
    RoomSelection,
    TeacherCoveringEditor,
    EditGroupNameInput,
    ActivitySelection,
    GroupNameInput,
    ActivityDetailsModal,
} from "./ActivityDetailsModal";

const apiState = vi.hoisted(() => ({ post: vi.fn() }));
vi.mock("../../tools/api", () => ({
    post: (...args) => apiState.post(...args),
}));

afterEach(async () => {
    await i18n.changeLanguage("fr");
});

// Phase 07 P0 (docs/I18n-Roadmap.md §P0): the per-sub-component "renders the fr labels /
// renders the en labels" pairs for TimeSelection, LocationSelection, RoomSelection,
// GroupNameInput and ActivitySelection were pure string-echoes. They are collapsed into this one
// bilingual smoke that still mounts each of them per locale and checks the representative
// translated copy plus the absence of a "translation missing" marker. The behaviour-carrying
// blocks below (TeacherCoveringEditor's conditional hours-counted question, EditGroupNameInput's
// `t`-prop reactivity) are kept.
describe.each(["fr", "en"])(
    "ActivityDetailsModal sub-selectors — bilingual smoke (%s)",
    (lng) => {
        const REPRESENTATIVE = {
            fr: {
                time: ["Début", "Fin"],
                placeLabel: "Lieu",
                location: "Choisir un lieu",
                room: "Choisir une salle",
                activity: "Choisir une activité",
                groupName: "Nom du groupe",
            },
            en: {
                time: ["Start", "End"],
                placeLabel: "Location",
                location: "Choose a location",
                room: "Choose a room",
                activity: "Choose an activity",
                groupName: "Group name",
            },
        };

        test("TimeSelection / LocationSelection / RoomSelection / ActivitySelection / GroupNameInput render translated copy", async () => {
            await i18n.changeLanguage(lng);
            const rep = REPRESENTATIVE[lng];

            const { unmount: u1 } = render(
                <TimeSelection
                    startTime={moment("2026-09-01T10:00:00")}
                    endTime={moment("2026-09-01T11:30:00")}
                    handleSelectTime={() => {}}
                />
            );
            for (const label of rep.time)
                expect(screen.getByText(label)).toBeInTheDocument();
            u1();

            // Regression: the labels above the select (both the multi-location <select> form and
            // the single-location static <p> variant) used to be a hardcoded "Lieu", shown
            // regardless of locale -- see docs/KnownIssues.md. Fixed via a new
            // `activityModal.placeLabel` key (French kept exactly as "Lieu" -- this is a distinct
            // field from the existing `locationLabel` key used elsewhere in this file, which
            // renders "Emplacement" in French).
            const { unmount: u2 } = render(
                <LocationSelection
                    locations={[
                        { id: 1, label: "Conservatoire" },
                        { id: 2, label: "Annexe" },
                    ]}
                    locationId={null}
                    handleSelectLocation={() => {}}
                />
            );
            expect(screen.getByText(rep.location)).toBeInTheDocument();
            expect(screen.getByText(rep.placeLabel)).toBeInTheDocument();
            u2();

            const { unmount: u2b } = render(
                <LocationSelection
                    locations={[{ id: 1, label: "Conservatoire" }]}
                    locationId={1}
                    handleSelectLocation={() => {}}
                />
            );
            expect(screen.getByText(rep.placeLabel)).toBeInTheDocument();
            u2b();

            const { unmount: u3 } = render(
                <RoomSelection
                    roomsConstrained={[]}
                    roomId={null}
                    roomRefs={[
                        { id: 10, label: "Salle Debussy" },
                        { id: 11, label: "Salle Ravel" },
                    ]}
                    handleSelectRoom={() => {}}
                />
            );
            expect(screen.getByText(rep.room)).toBeInTheDocument();
            u3();

            const { unmount: u4 } = render(
                <ActivitySelection
                    activities={[]}
                    activityId={0}
                    handleSelectActivity={() => {}}
                />
            );
            expect(screen.getByText(rep.activity)).toBeInTheDocument();
            u4();

            // RESTORED BY CODE REVIEW: the trailing comment in this file claimed GroupNameInput was
            // "still mounted per locale by the smoke describe above", but the prune removed it from
            // the import list and never rendered it — it was left with zero coverage.
            render(<GroupNameInput value="" onChange={() => {}} />);
            expect(screen.getByText(rep.groupName)).toBeInTheDocument();

            expect(document.body.textContent).not.toMatch(
                /translation missing/i
            );
        });
    }
);

describe("TeacherCoveringEditor", () => {
    const baseProps = {
        teacher: { id: 1, first_name: "Ada", last_name: "Lovelace" },
        areHoursCounted: false,
        potentialCoveringTeachers: [],
        teachers: [],
        onChange: () => {},
    };

    // The substitute-for label is split across text nodes ({t(...)} {first_name}{" "}{last_name}) —
    // kept (not a plain string-echo) to pin that the interpolated teacher name lands inside the
    // translated label in both locales. fr/en merged into one rerender under Phase 07 P0.
    test("interpolates the covered teacher's name into the substitute-for label (fr + en)", async () => {
        await i18n.changeLanguage("fr");
        const { rerender } = render(
            <TeacherCoveringEditor {...baseProps} coverTeacherId={null} />
        );
        expect(screen.getByText("Ada", { exact: false })).toHaveTextContent(
            "Remplaçant de Ada Lovelace"
        );
        expect(screen.getByText("PAS DE REMPLAÇANT")).toBeInTheDocument();

        await i18n.changeLanguage("en");
        rerender(
            <TeacherCoveringEditor {...baseProps} coverTeacherId={null} />
        );
        expect(screen.getByText("Ada", { exact: false })).toHaveTextContent(
            "Substitute for Ada Lovelace"
        );
        expect(screen.getByText("NO SUBSTITUTE")).toBeInTheDocument();
    });

    test("shows the hours-counted question only once a covering teacher is picked (French)", async () => {
        await i18n.changeLanguage("fr");
        const { rerender } = render(
            <TeacherCoveringEditor {...baseProps} coverTeacherId={null} />
        );
        expect(
            screen.queryByText("Heures comptées pour le professeur absent ?")
        ).not.toBeInTheDocument();

        rerender(<TeacherCoveringEditor {...baseProps} coverTeacherId={42} />);
        expect(
            screen.getByText("Heures comptées pour le professeur absent ?")
        ).toBeInTheDocument();
    });

    test("shows the hours-counted question only once a covering teacher is picked (English)", async () => {
        await i18n.changeLanguage("en");
        const { rerender } = render(
            <TeacherCoveringEditor {...baseProps} coverTeacherId={null} />
        );
        expect(
            screen.queryByText("Hours counted for the absent teacher?")
        ).not.toBeInTheDocument();

        rerender(<TeacherCoveringEditor {...baseProps} coverTeacherId={42} />);
        expect(
            screen.getByText("Hours counted for the absent teacher?")
        ).toBeInTheDocument();
    });
});

describe("EditGroupNameInput", () => {
    // Class component that reads `t` from props (the parent modal threads `t={t}` in) — no
    // useTranslation, so the test must supply a getFixedT bound to the "planning" namespace.
    const baseProps = {
        value: "Groupe X",
        onChange: () => {},
        onSave: () => {},
    };

    // The plain fr / en "renders the addon, save button and help alert" pair was a string-echo
    // (Phase 07 P0). The `t`-prop reactivity test below already asserts the fr copy, switches
    // language, and asserts the en copy — it is the mechanic worth keeping (this class reads `t`
    // from props rather than useTranslation, so a stale prop would silently keep the old locale).
    test("picks up a fresh t prop when the language changes", async () => {
        await i18n.changeLanguage("fr");
        const { rerender } = render(
            <EditGroupNameInput
                {...baseProps}
                t={i18n.getFixedT(null, "planning")}
            />
        );
        expect(screen.getByText("Nom du groupe")).toBeInTheDocument();
        expect(screen.getByText("Enregistrer")).toBeInTheDocument();

        await i18n.changeLanguage("en");
        rerender(
            <EditGroupNameInput
                {...baseProps}
                t={i18n.getFixedT(null, "planning")}
            />
        );
        expect(screen.queryByText("Nom du groupe")).not.toBeInTheDocument();
        expect(screen.getByText("Group name")).toBeInTheDocument();
        expect(screen.getByText("Save")).toBeInTheDocument();
    });
});

describe("ActivityDetailsModal — group name edit regression", () => {
    // Regression for the bug fixed here: toggleGroupNameEdit() used to only flip
    // isEditingGroup, leaving state.groupName at its initial null until the input's onChange
    // fired. Clicking edit then Save without typing sent group_name: null and wiped out the
    // existing name. toggleGroupNameEdit() now seeds groupName from the activity's current
    // value on entry.
    //
    // The class is mounted directly (unwrapped `t` prop, no withTranslation) with isAdmin/
    // isTeacher false and no students, so the only rendered tab body is the safe "no students"
    // placeholder — the heavier tab contents (ActivityEdition, YearlyCalendar,
    // TeacherCoveringEditor) are only constructed as unrendered element descriptors, per
    // TabbedComponent only mounting the active tab's body.
    const activity = {
        id: 999,
        group_name: "Original Group",
        activity_ref: { label: "Guitare", occupation_limit: 10 },
        users: [],
        options: [],
        teachers_activities: [],
        teacher: null,
        evaluation_level_ref_id: null,
    };

    const baseProps = {
        t: i18n.getFixedT(null, "planning"),
        generic: true, // skip componentDidMount's verifyTimeOverlap fetch
        isAdmin: false,
        isTeacher: false,
        room_refs: [
            {
                id: 10,
                location_id: 100,
                label: "Salle A",
                location: { id: 100 },
            },
        ],
        rooms: [{ id: 10, location_id: 100, label: "Salle A" }],
        teachers: [],
        seasons: [],
        closeModal: () => {},
        handleUpdateActivityInInstances: () => {},
        interval: {
            id: 1,
            is_validated: true,
            start: "2026-09-01T10:00:00",
            end: "2026-09-01T11:00:00",
            comment: null,
            activity_instance: {
                id: 55,
                room: { id: 10 },
                student_attendances: [],
                inactive_students: [],
                potential_covering_teachers: [],
                teachers_activity_instances: [],
                activity,
            },
        },
    };

    beforeEach(async () => {
        await i18n.changeLanguage("fr");
        apiState.post.mockReset();
        apiState.post.mockResolvedValue({ data: activity, error: null });
    });

    test("saving right after opening edit mode keeps the existing group name (does not send null)", async () => {
        render(<ActivityDetailsModal {...baseProps} />);

        expect(screen.getByText("Original Group")).toBeInTheDocument();

        fireEvent.click(
            screen.getByTitle("Éditer le nom du groupe de cette activité")
        );

        // The input should already show the current name, not be blank.
        expect(screen.getByRole("textbox")).toHaveValue("Original Group");

        fireEvent.click(screen.getByRole("button", { name: "Enregistrer" }));

        await waitFor(() => expect(apiState.post).toHaveBeenCalledTimes(1));
        expect(apiState.post).toHaveBeenCalledWith("/activity/999", {
            activity: { id: 999, group_name: "Original Group" },
        });
    });
});

describe("ActivityDetailsModal — verifyTimeOverlap", () => {
    // Regression for the bug fixed here: verifyTimeOverlap() read `this.props.id`, which
    // Planning.jsx never passes, so `/planning/overlap` was always POSTed with
    // `time_interval_id: undefined` — Postgres's `!= NULL` then excludes every row, so the
    // overlap check silently found zero conflicts for every interval. Fixed to read
    // `this.props.interval.id` instead.
    const activity = {
        id: 999,
        group_name: "Original Group",
        activity_ref: { label: "Guitare", occupation_limit: 10 },
        users: [],
        options: [],
        teachers_activities: [],
        teacher: null,
        evaluation_level_ref_id: null,
    };

    const baseProps = {
        t: i18n.getFixedT(null, "planning"),
        isAdmin: false,
        isTeacher: false,
        room_refs: [
            {
                id: 10,
                location_id: 100,
                label: "Salle A",
                location: { id: 100 },
            },
        ],
        rooms: [{ id: 10, location_id: 100, label: "Salle A" }],
        teachers: [],
        seasons: [],
        closeModal: () => {},
        handleUpdateActivityInInstances: () => {},
        interval: {
            id: 777,
            is_validated: true,
            start: "2026-09-01T10:00:00",
            end: "2026-09-01T11:00:00",
            comment: null,
            activity_instance: {
                id: 55,
                room: { id: 10 },
                student_attendances: [],
                inactive_students: [],
                potential_covering_teachers: [],
                teachers_activity_instances: [],
                activity,
            },
        },
    };

    beforeEach(async () => {
        await i18n.changeLanguage("fr");
    });

    afterEach(() => {
        delete global.fetch;
    });

    // `generic` is omitted (falsy), so componentDidMount's `if (!this.props.generic)
    // this.verifyTimeOverlap();` fires on mount, same as the real Planning.jsx flow.
    test("POSTs the real interval id as time_interval_id, not undefined", async () => {
        global.fetch = vi.fn().mockResolvedValue({
            ok: true,
            json: () => Promise.resolve({ teacher: null, room: null }),
        });

        render(<ActivityDetailsModal {...baseProps} />);

        await waitFor(() => expect(global.fetch).toHaveBeenCalledTimes(1));

        const [url, options] = global.fetch.mock.calls[0];
        expect(url).toBe("/planning/overlap");
        expect(JSON.parse(options.body).time_interval_id).toBe(777);
    });

    test("populates conflicting_interval / conflicting_interval_teacher from a non-empty overlap response", async () => {
        const conflictingRoom = { id: 42 };
        const conflictingTeacher = { id: 43 };
        global.fetch = vi.fn().mockResolvedValue({
            ok: true,
            json: () =>
                Promise.resolve({
                    teacher: conflictingTeacher,
                    room: conflictingRoom,
                }),
        });

        const ref = React.createRef();
        render(<ActivityDetailsModal {...baseProps} ref={ref} />);

        await waitFor(() =>
            expect(ref.current.state.conflicting_interval_teacher).toEqual(
                conflictingTeacher
            )
        );
        expect(ref.current.state.conflicting_interval).toEqual(conflictingRoom);
    });

    // Regression for a crash this fix makes reachable for the first time: the teacherBusy alert
    // (render(), `this.props.planning.user.first_name`) was unguarded, unlike every other
    // `this.props.planning` read in this file (`:887`, `:916`, `:939`, `:1089`), which all go
    // through `_.get(this.props.planning, "user.id")`. Before this fix, `/planning/overlap`
    // always returned `teacher: null`, so `conflicting_interval_teacher != null` was never true
    // and this line never ran. Now that a real conflict can come back, it does -- and crashes,
    // because `planning` is never actually a single planning-with-user object: real ERB views
    // pass either an array of time intervals (show_for_room.html.erb/show_all_rooms.html.erb,
    // `planning: @intervals` / `planning: time_intervals`) or omit the prop entirely
    // (show_for_conflict.html.erb passes `plannings:`, plural, instead). This test uses the
    // array shape. Render must reach the un-validated branch (`:1203`) where the alert lives,
    // which requires `interval.is_validated: false` and `isAdmin`/`isTeacher` true.
    //
    // Confirmed this fails (TypeError: Cannot read properties of undefined (reading
    // 'first_name')) against the unguarded `this.props.planning.user.first_name` this fix
    // replaces, before applying the `_.get(..., "user.first_name", "?")` guard.
    test("does not crash rendering the teacherBusy alert when `planning` is a plain array (show_for_room.html.erb shape), not a planning-with-user object", async () => {
        global.fetch = vi.fn().mockResolvedValue({
            ok: true,
            json: () =>
                Promise.resolve({
                    teacher: {
                        id: 88,
                        start: "2026-09-01T09:00:00",
                        end: "2026-09-01T10:00:00",
                        activity: { id: 5, room: { id: 10 } },
                        plannings: [
                            {
                                id: 1,
                                user: {
                                    id: 7,
                                    first_name: "Jean",
                                    last_name: "Dupont",
                                },
                            },
                        ],
                    },
                    room: null,
                }),
        });

        render(
            <ActivityDetailsModal
                {...baseProps}
                isAdmin
                userActivities={[]}
                locations={[]}
                planning={[
                    {
                        id: 1,
                        start: "2026-09-01T08:00:00",
                        end: "2026-09-01T09:00:00",
                    },
                ]}
                interval={{ ...baseProps.interval, is_validated: false }}
            />
        );

        const alert = await screen.findByText(/est déjà occupé/);
        expect(alert).toHaveTextContent('"? ?"');
    });

    // KnownIssues "verifyTimeOverlap() has no error handling for a non-200 response" fix: the
    // `.then().then()` chain had no `.catch`, so a non-200 (or a response whose body isn't valid
    // JSON) left an unhandled rejection with no user-visible feedback. A failed response is now
    // turned into a thrown error (checked via `response.ok` -- a non-200 can still return
    // parseable JSON, e.g. a `{ error: ... }` body, which would otherwise silently read as "no
    // conflict") and caught: an error is shown via swal (the same mechanism this component already
    // uses for other failures, see handleSaveActivityInstances' onSave).
    //
    // CODE REVIEW: the first version of this fix set `isValidated: false` on failure and this test
    // asserted exactly that -- but `this.state.isValidated` has zero readers anywhere in this file
    // (confirmed via grep); the real gate on the "create course" button is `conflicting_interval`
    // (`disabled={this.state.conflicting_interval || ...}`, below), which the `.catch` never
    // touched. So a failed check showed an error dialog but left the create button enabled,
    // letting a room/teacher overlap that was never actually checked get created unchecked
    // (`TimeIntervalController#create_activity_instances` does no server-side overlap validation
    // of its own -- this client-side check is the only guard). Fixed for real with a dedicated
    // `overlapCheckFailed` flag that's folded into the same `disabled` condition, instead of the
    // inert `isValidated`. This test now renders with `isAdmin` (so the creation UI -- including
    // the real "create course" button -- actually mounts) and asserts the button is genuinely
    // disabled, not just that some unread state field flipped.
    test("a non-200 /planning/overlap response disables the create-course button and surfaces an error, instead of an unhandled rejection", async () => {
        global.fetch = vi.fn().mockResolvedValue({
            ok: false,
            status: 500,
            json: () => Promise.reject(new Error("Unexpected token <")),
        });
        const consoleErrorSpy = vi
            .spyOn(console, "error")
            .mockImplementation(() => {});

        const ref = React.createRef();
        render(
            <ActivityDetailsModal
                {...baseProps}
                ref={ref}
                isAdmin
                userActivities={[]}
                locations={[]}
                // The "create course" UI (and its disabled-gated button) only renders for a
                // not-yet-validated slot -- an already-validated interval renders the tabbed
                // edit view instead (see render(), the `is_validated && state.activity` branch).
                interval={{ ...baseProps.interval, is_validated: false }}
            />
        );

        await waitFor(() =>
            expect(ref.current.state.overlapCheckFailed).toBe(true)
        );

        // The swal error dialog and the inline alert (render(), guarded by the same
        // overlapCheckFailed flag) both show this copy -- assert at least one landed rather than
        // getByText, which throws on the resulting multiple matches.
        expect(
            (
                await screen.findAllByText(
                    "Impossible de vérifier les chevauchements de créneaux. Veuillez réessayer."
                )
            ).length
        ).toBeGreaterThan(0);

        // Dismiss the dialog (matches the failure scenario this fix closes: the user sees the
        // error and dismisses it) -- swal marks the rest of the page aria-hidden while open, so
        // the real create button isn't queryable by role until it's closed.
        fireEvent.click(screen.getByRole("button", { name: "OK" }));

        const createButton = screen.getByRole("button", {
            name: /Créer ce cours/,
        });
        expect(createButton).toBeDisabled();

        expect(consoleErrorSpy).toHaveBeenCalled();

        consoleErrorSpy.mockRestore();
    });

    test("a later successful check clears overlapCheckFailed and re-enables the button", async () => {
        global.fetch = vi
            .fn()
            .mockResolvedValueOnce({
                ok: false,
                status: 500,
                json: () => Promise.reject(new Error("Unexpected token <")),
            })
            .mockResolvedValue({
                ok: true,
                json: () => Promise.resolve({ teacher: null, room: null }),
            });
        const consoleErrorSpy = vi
            .spyOn(console, "error")
            .mockImplementation(() => {});

        const ref = React.createRef();
        render(
            <ActivityDetailsModal
                {...baseProps}
                ref={ref}
                isAdmin
                userActivities={[]}
                locations={[]}
                interval={{ ...baseProps.interval, is_validated: false }}
            />
        );

        await waitFor(() =>
            expect(ref.current.state.overlapCheckFailed).toBe(true)
        );
        // Dismiss the error dialog -- swal marks the rest of the page aria-hidden while open.
        fireEvent.click(screen.getByRole("button", { name: "OK" }));
        expect(
            screen.getByRole("button", { name: /Créer ce cours/ })
        ).toBeDisabled();

        // Re-fires verifyTimeOverlap via handleSelectTime, this time against the success mock.
        fireEvent.change(screen.getAllByDisplayValue("10:00")[0], {
            target: { value: "09:00" },
        });

        await waitFor(() =>
            expect(ref.current.state.overlapCheckFailed).toBe(false)
        );
        expect(
            screen.getByRole("button", { name: /Créer ce cours/ })
        ).not.toBeDisabled();

        consoleErrorSpy.mockRestore();
    });
});

describe("ActivityDetailsModal — close button i18n", () => {
    // Regression: both of this file's default-export close buttons (the validated-interval view
    // and the unvalidated/create-activity view) rendered a hardcoded "Fermer" regardless of
    // locale -- see docs/KnownIssues.md. Fixed to reuse `common:actions.close`, the same key
    // other modals in this app already use for a close button.
    const activity = {
        id: 999,
        group_name: "Original Group",
        activity_ref: { label: "Guitare", occupation_limit: 10 },
        users: [],
        options: [],
        teachers_activities: [],
        teacher: null,
        evaluation_level_ref_id: null,
    };

    const baseProps = {
        t: i18n.getFixedT(null, "planning"),
        generic: true,
        isAdmin: false,
        isTeacher: false,
        room_refs: [
            {
                id: 10,
                location_id: 100,
                label: "Salle A",
                location: { id: 100 },
            },
        ],
        rooms: [{ id: 10, location_id: 100, label: "Salle A" }],
        teachers: [],
        seasons: [],
        closeModal: () => {},
        handleUpdateActivityInInstances: () => {},
        interval: {
            id: 1,
            is_validated: true,
            start: "2026-09-01T10:00:00",
            end: "2026-09-01T11:00:00",
            comment: null,
            activity_instance: {
                id: 55,
                room: { id: 10 },
                student_attendances: [],
                inactive_students: [],
                potential_covering_teachers: [],
                teachers_activity_instances: [],
                activity,
            },
        },
    };

    afterEach(async () => {
        await i18n.changeLanguage("fr");
    });

    test.each(["fr", "en"])(
        "validated-interval view close button (%s)",
        async (lng) => {
            await i18n.changeLanguage(lng);
            render(<ActivityDetailsModal {...baseProps} />);

            expect(
                screen.getByRole("button", {
                    name: lng === "fr" ? "Fermer" : "Close",
                })
            ).toBeInTheDocument();
        }
    );

    test.each(["fr", "en"])(
        "unvalidated/create-activity view close button (%s)",
        async (lng) => {
            await i18n.changeLanguage(lng);
            render(
                <ActivityDetailsModal
                    {...baseProps}
                    interval={{ ...baseProps.interval, is_validated: false }}
                />
            );

            expect(
                screen.getByRole("button", {
                    name: lng === "fr" ? "Fermer" : "Close",
                })
            ).toBeInTheDocument();
        }
    );
});

// GroupNameInput and ActivitySelection had fr/en "renders the label" string-echo pairs only —
// removed under Phase 07 P0. Both components are mounted per locale by the "ActivityDetailsModal
// sub-selectors — bilingual smoke" describe above. (GroupNameInput's mount was RESTORED BY CODE
// REVIEW: the prune dropped it from the import list and never re-rendered it, so this comment had
// become false and the component was left with zero coverage anywhere in the suite.)
