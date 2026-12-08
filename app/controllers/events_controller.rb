class EventsController < ApplicationController
  KINDS = LicenseEvent::KINDS

  def index
    scope = LicenseEvent.includes(license: [:account, :plan], actor: []).recent
    scope = scope.where(kind: params[:kind]) if KINDS.include?(params[:kind])
    scope = scope.where(license_id: License.where(account_id: params[:account_id])) if params[:account_id].present?

    @page = paginate(scope)
    @kind_counts = LicenseEvent.group(:kind).count
  end
end
