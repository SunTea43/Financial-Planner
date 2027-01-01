class BalanceSheetsController < ApplicationController
  before_action :set_balance_sheet, only: [ :show, :edit, :update, :destroy, :report, :duplicate ]
  before_action :set_account, only: [ :new, :create ]

  def index
    @account_id = params[:account_id]
    @accounts = current_user.accounts.order(:name)
    @balance_sheets = current_user.balance_sheets.includes(:account, :assets, :liabilities)
                                   .by_account(@account_id)
                                   .latest
  end

  def show
  end

  def new
    @balance_sheet = current_user.balance_sheets.build
    @balance_sheet.account = @account if @account
    @balance_sheet.recorded_at = Time.current
    @balance_sheet.assets.build if @balance_sheet.assets.empty?
    @balance_sheet.liabilities.build if @balance_sheet.liabilities.empty?
  end

  def create
    @balance_sheet = current_user.balance_sheets.build(balance_sheet_params)
    set_account_from_params
    @balance_sheet.recorded_at = parse_recorded_at || Time.current

    if @balance_sheet.save
      redirect_to @balance_sheet, notice: I18n.t("controllers.balance_sheets.created")
    else
      render :new, status: :unprocessable_entity
    end
  end

  def edit
  end

  def update
    @balance_sheet.assign_attributes(balance_sheet_params)
    set_account_from_params
    parsed_time = parse_recorded_at
    @balance_sheet.recorded_at = parsed_time if parsed_time
    if @balance_sheet.save
      redirect_to @balance_sheet, notice: I18n.t("controllers.balance_sheets.updated")
    else
      render :edit, status: :unprocessable_entity
    end
  end

  def destroy
    @balance_sheet.destroy
    redirect_to balance_sheets_path, notice: I18n.t("controllers.balance_sheets.deleted")
  end

  def report
    @conversion_options_enabled = @balance_sheet.account&.use_conversion_factors?
    @assets_base_currency = assets_base_currency
    @assets_currency = @conversion_options_enabled ? parse_assets_currency : nil
    @assets_conversion_factor_input = params[:assets_conversion_factor].to_s
    @assets_conversion_factor = @conversion_options_enabled ? resolve_assets_conversion_factor : BigDecimal("1")
    @assets_chart_data = prepare_assets_chart_data
    @liabilities_chart_data = prepare_liabilities_chart_data
    @historical_start_date = parse_historical_start_date
    @historical_chart_data = prepare_historical_chart_data

    respond_to do |format|
      format.html
      format.pdf do
        # PDF generation could be added here with prawn or wicked_pdf
        redirect_to @balance_sheet, notice: I18n.t("controllers.balance_sheets.pdf_pending")
      end
    end
  end

  def duplicate
    @new_balance_sheet = current_user.balance_sheets.build(
      account_id: @balance_sheet.account_id,
      recorded_at: Time.current,
      notes: @balance_sheet.notes
    )

    # Construir activos duplicados
    @balance_sheet.assets.each do |asset|
      @new_balance_sheet.assets.build(
        name: asset.name,
        item_type: asset.item_type,
        category: asset.category,
        amount: asset.amount,
        description: asset.description
      )
    end

    # Construir pasivos duplicados
    @balance_sheet.liabilities.each do |liability|
      @new_balance_sheet.liabilities.build(
        name: liability.name,
        item_type: liability.item_type,
        amount: liability.amount,
        description: liability.description
      )
    end

    if @new_balance_sheet.save
      redirect_to edit_balance_sheet_path(@new_balance_sheet), notice: I18n.t("controllers.balance_sheets.duplicated")
    else
      redirect_to @balance_sheet, alert: I18n.t("controllers.balance_sheets.duplicate_error", errors: @new_balance_sheet.errors.full_messages.join(", "))
    end
  end

  private

  ACTIONS_WITH_ITEMS = %w[show report duplicate].freeze

  def set_balance_sheet
    scope = current_user.balance_sheets
    scope = scope.includes(:assets, :liabilities) if action_name.in?(ACTIONS_WITH_ITEMS)
    @balance_sheet = scope.find(params[:id])
  end

  def set_account
    @account = current_user.accounts.find(params[:account_id]) if params[:account_id].present?
  end

  def balance_sheet_params
    params.require(:balance_sheet).permit(:notes,
      assets_attributes: [ :id, :name, :item_type, :category, :amount, :description, :position, :_destroy ],
      liabilities_attributes: [ :id, :name, :item_type, :amount, :description, :position, :_destroy ])
  end

  def parse_recorded_at
    return nil unless params[:balance_sheet] && params[:balance_sheet][:recorded_at].present?
    Time.zone.parse(params[:balance_sheet][:recorded_at])
  rescue ArgumentError, TypeError
    nil
  end

  def set_account_from_params
    if params[:balance_sheet][:account_id].present?
      @balance_sheet.account = current_user.accounts.find_by(id: params[:balance_sheet][:account_id])
    end
  end

  def prepare_assets_chart_data
    assets_by_category = @balance_sheet.assets.group_by(&:category)

    labels = []
    values = []

    assets_by_category.each do |category, assets|
      labels << (category || "Sin categoría")
      values << (assets.sum(&:amount) * @assets_conversion_factor).to_f
    end

    {
      labels: labels,
      values: values
    }
  end

  def parse_assets_conversion_factor
    raw_factor = params[:assets_conversion_factor]
    return nil if raw_factor.blank?

    parsed_factor = BigDecimal(raw_factor.to_s)
    parsed_factor.positive? ? parsed_factor : nil
  rescue ArgumentError
    nil
  end

  def parse_assets_currency
    return nil if params[:assets_currency].blank?

    candidate = params[:assets_currency].to_s.upcase.gsub(/[^A-Z]/, "").first(6)
    Account::SUPPORTED_CURRENCIES.key?(candidate) ? candidate : nil
  end

  def assets_base_currency
    @balance_sheet.account&.preferred_currency || Account::DEFAULT_CURRENCY
  end

  def resolve_assets_conversion_factor
    parse_assets_conversion_factor || current_assets_exchange_rate || BigDecimal("1")
  end

  def current_assets_exchange_rate
    return nil unless @assets_currency.present?

    ExchangeRate.latest_rate(base_currency: @assets_base_currency, quote_currency: @assets_currency)
  end

  def prepare_liabilities_chart_data
    liabilities_by_type = @balance_sheet.liabilities.group_by(&:item_type)

    labels = []
    values = []

    liabilities_by_type.each do |item_type, liabilities|
      labels << item_type.humanize
      values << (liabilities.sum(&:amount) * @assets_conversion_factor).to_f
    end

    {
      labels: labels,
      values: values
    }
  end

  def parse_historical_start_date
    return nil if params[:historical_start_date].blank?

    date = Date.iso8601(params[:historical_start_date].to_s)
    return date if date <= @balance_sheet.recorded_at.to_date

    flash.now[:alert] = I18n.t("views.balance_sheets.report.history_filter.invalid_date")
    nil
  rescue Date::Error
    flash.now[:alert] = I18n.t("views.balance_sheets.report.history_filter.invalid_date")
    nil
  end

  def prepare_historical_chart_data
    historical_sheets = current_user.balance_sheets
                                    .where(account_id: @balance_sheet.account_id)
                                    .where("recorded_at <= ?", @balance_sheet.recorded_at)
                                    .order(recorded_at: :asc, id: :asc)

    historical_sheets = if @historical_start_date
      historical_sheets.where("recorded_at >= ?", @historical_start_date.in_time_zone)
    else
      historical_sheets.last(12)
    end

    labels = historical_sheets.map { |bs| bs.recorded_at.strftime("%d/%m/%Y") }
    assets_data = historical_sheets.map(&:total_assets)
    liabilities_data = historical_sheets.map(&:total_liabilities)
    net_worth_data = historical_sheets.map(&:net_worth)

    {
      labels: labels,
      assetsData: assets_data,
      liabilitiesData: liabilities_data,
      netWorthData: net_worth_data
    }
  end
end
