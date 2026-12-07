# frozen_string_literal: true

class TimeIntervalController < ApplicationController
  skip_before_action :verify_authenticity_token, only: [:delete]
  rescue_from ActiveRecord::RecordInvalid, with: :rescue_from_invalid

  def has_overlap_room
    interval = TimeInterval.new(start: params[:start], end: params[:end])
    # if there is an overlap, we return the time_interval and room that conflict
    render json: interval.overlap_room(params[:room_id]), adapter: nil
  end

  def has_overlap_teacher
    interval = TimeInterval.new(start: params[:start], end: params[:end])
    # if there is an overlap, we return the time_interval and room that conflict
    render json: interval.overlap_teacher(params[:teacher_id]), include: { plannings: { include: [:user] } },
           adapter: nil
  end

  def available_appointments_intervals
    render json: TimeIntervals.available_appointments(Season.find(params[:season_id]))
  end

  def edit_activity_instance
    room = Room.find(params[:interval][:room_id])
    location = Location.find(params[:interval][:location_id])

    activity = Activity.includes(:activity_ref, :users, :location,
                                 { time_interval: [:plannings] }).find(params[:interval][:activity][:id])
    activity.change_activity_ref(params[:interval][:activityId])
    activity.room = room
    activity.location = location
    activity.change_teachers(params[:interval][:teachers].to_unsafe_h)
  end

  def details
    interval = TimeInterval
               .includes({
                           comment: {},
                           activity_instance: {
                             student_attendances: {
                               user: {}
                             },
                             activity: {
                               options: {
                                 desired_activity: {
                                   activity_application: [:user]
                                 }
                               },
                               activity_ref: {},
                               users: {
                                 levels: %i[evaluation_level_ref activity_ref],
                                 activity_refs: {},
                                 teachers_activity_refs: {},
                                 activity_applications: {
                                   desired_activities: {}
                                 }
                               },
                               room: {},
                               teachers_activities: {
                                 teacher: {}
                               }
                             },
                             room: {},
                             teachers_activity_instances: {
                               teacher: {}
                             },
                             cover_teacher: {}
                           }
                         })
               .find(params[:id])

    # Every nested `User` node below is scoped to TimeInterval::PLANNING_SAFE_USER_FIELDS (same
    # allowlist as TimeInterval.planning_include_tree) -- plain as_json has no built-in field
    # curation, so an unscoped node dumps every column, including authentication_token.
    #
    # Of the two methods formerly listed under `methods:`, only `inactive_students`
    # (ActivityInstance#inactive_students) actually returns real `User` records with no field
    # scoping of its own -- moved into `include:` with its own `only:` below, since `methods:`
    # sits outside the `include:` tree and gets no scoping at all. `potential_covering_teachers`
    # already ends in `.map(&:id)` (see ActivityInstance#potential_covering_teachers): it returns
    # plain integer ids, nothing to scope, so it stays under `methods:` unchanged.
    safe_user_fields = TimeInterval::PLANNING_SAFE_USER_FIELDS

    @interval = interval.as_json include: {
      comment: {},
      activity_instance: {
        include: {
          activity: {
            include: {
              options: {
                include: {
                  desired_activity: {
                    include: {
                      activity_application: {
                        include: { user: { only: safe_user_fields } }
                      }
                    }
                  }
                }
              },
              activity_ref: {},
              users: {
                only: safe_user_fields,
                include: {
                  levels: {
                    include: %i[evaluation_level_ref activity_ref]
                  },
                  activity_refs: {},
                  teachers_activity_refs: {},
                  activity_application: {
                    include: {
                      desired_activities: {}
                    }
                  }
                }
              },
              room: {},
              teacher: { only: safe_user_fields },
              teachers_activities: {
                include: {
                  teacher: { only: safe_user_fields }
                }
              },
              activity_instances: {
                only: :id,
                include: :time_interval
              }
            }
          },
          cover_teacher: { only: safe_user_fields },
          student_attendances: {
            include: {
              user: { only: safe_user_fields }
            }
          },
          room: {},
          teachers_activity_instances: {
            include: {
              teacher: { only: safe_user_fields }
            }
          },
          inactive_students: { only: safe_user_fields }
        },
        methods: :potential_covering_teachers
      }
    }

    render json: @interval
  end

  def delete
    time_interval = TimeInterval.find(params[:id])

    raise IntervalTakenError, "err_interval_validated" if !current_user.is_admin? && time_interval.is_validated

    time_interval.destroy

    render json: { id: time_interval.id }, status: :ok
  rescue IntervalTakenError
    render json: { errors: ["err_interval_not_found"] }, status: :bad_request
  rescue ActiveRecord::RecordNotFound
    render json: { errors: ["err_interval_not_found"] }, status: :not_found
  end

  def check_conflicts_mass_update
    Season.current
    time_interval = TimeInterval.find(params[:time_interval_id])
    instance = ActivityInstance.find(params[:instance_id])

    new_time_intervals = time_interval.generate_for_rest_of_season.select do |i|
      i[:start] != time_interval.start || i[:end] != time_interval.end
    end

    results = { conflicts: [], success: 0 }
    new_time_intervals.each do |interval|
      ti = TimeInterval.new(start: interval[:start], end: interval[:end])
      ti.change_start_and_end(interval[:start], interval[:end])

      #  Here we only want to know if there is a conflict
      if (conflict_type = ti.check_for_conflict(instance.teacher, instance.room))
        results[:conflicts] << conflict_type
      else
        results[:success] += 1
      end
    end

    render json: results.to_json
  end

  # Paramètres :
  # - { activity :
  #  * availabilityTimeIntervalId
  #  * teachers
  #  * activityRefId
  #  * roomId
  #  * groupName
  #  * startTime
  #  * endTime
  #    }
  # - { activityInstances []
  #  * start
  #  * end
  # }

  def create_activity_instances
    availability = TimeInterval.includes(
      :time_slots,
      :plannings
    ).find(params[:activity][:availabilityTimeIntervalId])

    intervals = []
    teacher_id = params[:activity][:teachers].to_unsafe_h.key(true)

    Activity.transaction do
      interval = availability.deep_clone

      activity_ref = ActivityRef.find(params[:activity][:activityRefId])
      room = Room.find(params[:activity][:roomId])
      location = room.location

      activity = Activity.create!(
        time_interval: interval,
        activity_ref: activity_ref,
        room: room,
        location: location,
        instruments: activity_ref.instruments # instantiates ref's template positions
      )
      activity.add_teacher(teacher_id, true)

      # NOTE: Pourquoi fait-on un reload ici ?
      # Il y avait un problème de synchro de données avec la base
      activity.teachers_activities.reload

      # Mise-à-Jour de l'interval
      # (possibilité de changement entre l'intervale de départ(dispo) et la création(activité))
      interval.activity = activity
      interval.is_validated = true
      interval.kind = "c"
      interval.start = params[:activity][:startTime]
      interval.end = params[:activity][:endTime]
      interval.save

      # Création des instances de l'activité et des time interval correspondant
      intervals = activity.create_instances(params[:activityInstances].map do |i|
        {
          start: DateTime.parse(i[:start]),
          end: DateTime.parse(i[:end])
        }
      end)

      # Supprimer l'intervalle de disponibilité initial
      availability.destroy!
    end

    Activities::AssignGroupsNames
      .new(User.find(teacher_id), Season.from_interval(availability).first)
      .execute

    # `include: []`: same cycle as ActivityController#create (see docs/KnownIssues.md history) --
    # TimeIntervalSerializer's activity_instance -> ActivityInstanceSerializer's activity ->
    # ActivitySerializer's time_interval loops forever under the app-wide `default_includes = "**"`
    # (every created instance's activity_instance points back to this same activity). The frontend
    # (planning/Planning.jsx's handleCreateActivityInstances) only checks the response status, not
    # this body, so dropping the nested includes here is safe.
    render json: intervals, each_serializer: TimeIntervalSerializer, include: []
  end

  private

  def rescue_from_invalid(exception)
    render json: { errors: exception.record.errors[:base] }, status: 400
  end
end
