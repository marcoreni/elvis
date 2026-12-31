# frozen_string_literal: true

class CommentsController < ApplicationController
  # The only real polymorphic targets this app attaches comments to (every
  # `as: :commentable` association across app/models). Anything else is rejected
  # outright, so a request can't attach a comment to an arbitrary record just by
  # guessing its id/type.
  ALLOWED_COMMENTABLE_TYPES = %w[ActivityApplication PaymentSchedule TimeInterval].freeze

  def create
    commentable = resolve_authorized_commentable!

    @comment = Comment.create!(create_or_update_params.merge(user_id: current_user.id))
    @comment.association(:commentable).target = commentable

    @commentable = @comment.commentable

    res = if @commentable.class.method_defined?(:comments)
            @commentable.comments
          else
            @commentable.comment
          end

    render json: res, include: [:user]
  end

  def update
    @comment = Comment.find(params[:id])
    authorize! :manage, @comment

    commentable = resolve_authorized_commentable!

    @comment.update(create_or_update_params)
    @comment.association(:commentable).target = commentable

    @commentable = @comment.commentable

    res = if @commentable.class.method_defined?(:comments)
            @commentable.comments
          else
            @commentable.comment
          end

    render json: res, include: [:user]
  end

  def destroy
    comment = Comment.find(params[:id])
    authorize! :manage, comment

    comment.destroy

    render json: {}
  end

  private

  # :user_id is deliberately excluded -- the comment's author is always current_user
  # (#create) or left untouched (#update), never client-supplied.
  def create_or_update_params
    params.require(:comment).permit(:commentable_id, :commentable_type, :content)
  end

  # commentable_id/commentable_type are fully client-controlled, so a request could
  # otherwise attach/re-point a comment to any record in the database by guessing its
  # id -- regardless of whether current_user has any relationship to it. Validate both
  # the type (against the allowlist above) and that current_user can actually access
  # that specific record before #create/#update proceed.
  #
  # ActivityApplication uses :edit, not :manage: a teacher reviewing an assigned
  # application (Abilities::ActivityApplicationAbilities) only holds [:read, :edit],
  # never :manage, which RemoveController also treats as "can destroy this record" --
  # too much to grant just for commenting. :edit matches this teacher's other
  # ActivityApplication actions (activities_applications_controller.rb) and any
  # :manage rule (owner/admin) already satisfies an :edit check, so nothing narrows
  # for them. PaymentSchedule/TimeInterval have no :edit rule, so they keep :manage.
  def resolve_authorized_commentable!
    comment_params = params.require(:comment)
    type = comment_params[:commentable_type]
    id = comment_params[:commentable_id]

    raise CanCan::AccessDenied unless ALLOWED_COMMENTABLE_TYPES.include?(type)

    commentable = type.constantize.find(id)
    required_action = type == "ActivityApplication" ? :edit : :manage
    authorize! required_action, commentable
    commentable
  end
end
