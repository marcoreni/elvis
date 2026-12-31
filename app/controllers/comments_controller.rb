# frozen_string_literal: true

class CommentsController < ApplicationController
  # The only real polymorphic targets this app attaches comments to (every
  # `as: :commentable` association across app/models). Anything else is rejected
  # outright, so a request can't attach a comment to an arbitrary record just by
  # guessing its id/type.
  ALLOWED_COMMENTABLE_TYPES = %w[ActivityApplication PaymentSchedule TimeInterval].freeze

  def create
    resolve_authorized_commentable!

    @comment = Comment.create!(create_or_update_params.merge(user_id: current_user.id))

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

    resolve_authorized_commentable!

    @comment.update(create_or_update_params)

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
  # the type (against the allowlist above) and that current_user can actually manage
  # that specific record before #create/#update proceed.
  def resolve_authorized_commentable!
    comment_params = params.require(:comment)
    type = comment_params[:commentable_type]
    id = comment_params[:commentable_id]

    raise CanCan::AccessDenied unless ALLOWED_COMMENTABLE_TYPES.include?(type)

    commentable = type.constantize.find(id)
    authorize! :manage, commentable
    commentable
  end
end
