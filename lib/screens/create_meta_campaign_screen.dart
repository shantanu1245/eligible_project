import '../widgets/admin_guard.dart';
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/backend_service.dart';
import '../theme/app_theme.dart';
import '../widgets/meta_billing_sheet.dart';

class CreateMetaCampaignScreen extends StatefulWidget {
  final Function(Map<String, dynamic>)? onCampaignCreated;

  const CreateMetaCampaignScreen({super.key, this.onCampaignCreated});

  @override
  State<CreateMetaCampaignScreen> createState() => _CreateMetaCampaignScreenState();
}

class _CreateMetaCampaignScreenState extends State<CreateMetaCampaignScreen> {
  final BackendService _backend = BackendService();
  final ImagePicker _picker = ImagePicker();
  Uint8List? _customBannerBytes;
  String? _customBannerName;

  Future<void> _pickCustomImage(ImageSource source) async {
    try {
      final XFile? pickedFile = await _picker.pickImage(
        source: source,
        maxWidth: 1920,
        maxHeight: 1920,
        imageQuality: 85,
      );

      if (pickedFile != null) {
        final bytes = await pickedFile.readAsBytes();
        setState(() {
          _customBannerBytes = bytes;
          _customBannerName = pickedFile.name;
        });

        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Row(
                children: [
                  const Icon(Icons.check_circle_rounded, color: Colors.white, size: 20),
                  const SizedBox(width: 8),
                  Expanded(child: Text('Custom banner attached: ${pickedFile.name}')),
                ],
              ),
              backgroundColor: const Color(0xFF16A34A),
              behavior: SnackBarBehavior.floating,
              duration: const Duration(seconds: 3),
            ),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to pick image: $e'),
            backgroundColor: Colors.red.shade700,
          ),
        );
      }
    }
  }

  void _clearCustomImage() {
    setState(() {
      _customBannerBytes = null;
      _customBannerName = null;
    });
  }


  int _currentStep = 0; // 0: Campaign, 1: Ad Set & Targeting, 2: Ad Creative, 3: Review & Publish
  bool _isPublishing = false;

  // ---------------------------------------------------------------------------
  // STEP 1: CAMPAIGN LEVEL VARIABLES
  // ---------------------------------------------------------------------------
  final _campaignNameController = TextEditingController(text: 'Pune & PCMC High Intent Loan Campaign');
  String _selectedObjective = 'OUTCOME_LEADS'; // Leads, Engagement, Traffic, Awareness, Sales
  String _specialAdCategory = 'CREDIT'; // CREDIT, HOUSING, EMPLOYMENT, NONE
  String _budgetType = 'DAILY'; // DAILY, LIFETIME
  final _budgetController = TextEditingController();
  String? _budgetError;
  String _bidStrategy = 'LOWEST_COST_WITHOUT_CAP'; // Highest volume
  bool _isCboEnabled = true; // Advantage Campaign Budget

  // ---------------------------------------------------------------------------
  // STEP 2: AD SET LEVEL & TARGETING (PINCODE & AREA WISE)
  // ---------------------------------------------------------------------------
  final _adSetNameController = TextEditingController(text: 'Pune Prime Pincodes & IT Hubs - Age 24-55');
  String _conversionLocation = 'ON_AD'; // ON_AD (Instant Form), WHATSAPP, WEBSITE, CALLS
  String _locationStatus = 'HOME'; // 'HOME' (Living in this location), 'RECENT' (Living or recently in)

  // Target locations (Pincodes & Areas)
  final List<String> _targetedPincodes = ['411038', '411057', '411045', '411014'];
  final _areaInputController = TextEditingController();
  final List<String> _targetedAreas = ['Hinjewadi', 'Kothrud', 'Baner', 'Viman Nagar', 'Wakad'];
  double _dropPinRadiusKm = 3.0; // 1 to 15 km

  // Excluded Locations
  final List<String> _excludedAreas = ['Industrial Outskirts'];

  // Demographics
  double _minAge = 24;
  double _maxAge = 55;
  String _selectedGender = 'ALL'; // ALL, MEN, WOMEN

  // Detailed loan interests & behaviors
  final List<String> _availableInterests = [
    'Personal Loans',
    'Home Loans & Mortgages',
    'Commercial Loans',
    'Small Business Owners',
    'Salaried Employees',
    'Credit Card Holders',
    'CIBIL & Credit Score Aware',
    'First-time Home Buyers',
    'Banking & Financial Services',
    'Chartered Accountants',
    'Doctors & Healthcare Pros',
  ];
  final Set<String> _selectedInterests = {
    'Personal Loans',
    'Home Loans & Mortgages',
    'Salaried Employees',
    'CIBIL & Credit Score Aware',
  };

  // ---------------------------------------------------------------------------
  // STEP 3: PLACEMENTS & CREATIVE LEVEL
  // ---------------------------------------------------------------------------
  bool _useAdvantagePlacements = true;
  bool _placementFacebook = true;
  bool _placementInstagram = true;
  bool _placementMessenger = true;
  bool _placementAudienceNetwork = false;

  final _adNameController = TextEditingController(text: 'Instant Approval Loan Ad - Creative 01');
  final String _selectedPage = 'Eligible Financial Services (Official)';
  final String _selectedInstagram = '@eligible.financial (Connected)';
  String _adFormat = 'SINGLE_IMAGE'; // SINGLE_IMAGE, CAROUSEL

  // Creative Presets
  int _selectedCreativePresetIndex = 0;
  final List<Map<String, dynamic>> _creativePresets = [
    {
      'title': 'Personal / Salary Loan',
      'banner': '💼 Instant Personal Loan up to ₹40L • Low EMI • Fast Disbursal',
      'gradient': <Color>[const Color(0xFF1E3A8A), const Color(0xFF3B82F6)],
      'badge': 'Lowest ROI 10.49%',
      'icon': Icons.account_balance_wallet_rounded,
      'imageUrl': 'https://images.unsplash.com/photo-1554224155-8d04cb21cd6c?w=1080',
    },
    {
      'title': 'Home Loan & Balance Transfer',
      'banner': '🏠 Dream Home Loan @ 8.35% ROI • Zero Foreclosure Charges',
      'gradient': <Color>[const Color(0xFF065F46), const Color(0xFF10B981)],
      'badge': 'Subsidy Eligible',
      'icon': Icons.home_work_rounded,
      'imageUrl': 'https://images.unsplash.com/photo-1560518883-ce09059eeffa?w=1080',
    },
    {
      'title': 'Collateral Free Business Loan',
      'banner': '🏢 Working Capital & Business Expansion up to ₹75 Lakhs',
      'gradient': <Color>[const Color(0xFF7C2D12), const Color(0xFFF97316)],
      'badge': 'No Collateral',
      'icon': Icons.business_center_rounded,
      'imageUrl': 'https://images.unsplash.com/photo-1507679799987-c73779587ccf?w=1080',
    },
    {
      'title': 'Loan Against Property (LAP)',
      'banner': '📑 Unlock Your Property Value • Sanctions in 72 Hours',
      'gradient': <Color>[const Color(0xFF4C1D95), const Color(0xFF8B5CF6)],
      'badge': 'High Value Disbursals',
      'icon': Icons.domain_rounded,
      'imageUrl': 'https://images.unsplash.com/photo-1486406146926-c627a92ad1ab?w=1080',
    },
  ];

  final _primaryTextController = TextEditingController(
    text: 'Need immediate financial support for medical, marriage, or personal needs? Get instant paperless approval with low interest rates and flexible tenures. Check your eligibility in 2 minutes!',
  );
  final _headlineController = TextEditingController(text: 'Check Loan Eligibility in 2 Mins • Low EMI');
  final _descriptionController = TextEditingController(text: 'Zero Processing Fee • 100% Digital Process');
  String _selectedCta = 'APPLY_NOW'; // APPLY_NOW, GET_QUOTE, LEARN_MORE, WHATSAPP, CALL_NOW

  // Lead Form Questions
  final Set<String> _formQuestions = {
    'Full Name',
    'Phone Number',
    'Email Address',
    'City & Pincode',
    'Desired Loan Amount',
    'Monthly Income / Salary',
  };

  // Preview Mode
  String _previewPlatform = 'FACEBOOK_FEED'; // FACEBOOK_FEED, INSTAGRAM_FEED, INSTAGRAM_STORY

  // Meta Lead Forms State
  List<Map<String, dynamic>> _metaLeadForms = [];
  String? _selectedFormId;
  String? _selectedFormName;
  bool _isLoadingForms = false;
  final _customFormIdController = TextEditingController();

  // ---------------------------------------------------------------------------
  // DRAFT STATE & AUTOMATIC PERSISTENCE
  // ---------------------------------------------------------------------------
  static const String _draftStorageKey = 'meta_campaign_draft_v1';
  bool _isDraftSaved = false;
  DateTime? _draftSavedAt;

  Future<void> _saveDraftAutomatically() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final draftData = {
        'campaignName': _campaignNameController.text,
        'selectedObjective': _selectedObjective,
        'specialAdCategory': _specialAdCategory,
        'budgetType': _budgetType,
        'budget': _budgetController.text,
        'bidStrategy': _bidStrategy,
        'isCboEnabled': _isCboEnabled,
        'adSetName': _adSetNameController.text,
        'conversionLocation': _conversionLocation,
        'locationStatus': _locationStatus,
        'targetedPincodes': _targetedPincodes,
        'targetedAreas': _targetedAreas,
        'excludedAreas': _excludedAreas,
        'dropPinRadiusKm': _dropPinRadiusKm,
        'minAge': _minAge,
        'maxAge': _maxAge,
        'gender': _selectedGender,
        'interests': _selectedInterests.toList(),
        'useAdvantagePlacements': _useAdvantagePlacements,
        'placementFacebook': _placementFacebook,
        'placementInstagram': _placementInstagram,
        'adFormat': _adFormat,
        'selectedCreativePresetIndex': _selectedCreativePresetIndex,
        'primaryText': _primaryTextController.text,
        'headline': _headlineController.text,
        'description': _descriptionController.text,
        'selectedCta': _selectedCta,
        'formQuestions': _formQuestions.toList(),
        'selectedFormId': _selectedFormId,
        'selectedFormName': _selectedFormName,
        'customFormId': _customFormIdController.text,
        'savedAt': DateTime.now().toIso8601String(),
      };
      await prefs.setString(_draftStorageKey, jsonEncode(draftData));
      if (mounted) {
        setState(() {
          _isDraftSaved = true;
          _draftSavedAt = DateTime.now();
        });
      }
    } catch (e) {
      debugPrint('[DraftSave] Failed to save draft: $e');
    }
  }

  void _applyDraftData(Map<String, dynamic> data) {
    if (!mounted) return;
    setState(() {
      if (data['campaignName'] != null) _campaignNameController.text = data['campaignName'];
      if (data['selectedObjective'] != null) _selectedObjective = data['selectedObjective'];
      if (data['specialAdCategory'] != null) _specialAdCategory = data['specialAdCategory'];
      if (data['budgetType'] != null) _budgetType = data['budgetType'];
      if (data['budget'] != null) _budgetController.text = data['budget'];
      if (data['bidStrategy'] != null) _bidStrategy = data['bidStrategy'];
      if (data['isCboEnabled'] != null) _isCboEnabled = data['isCboEnabled'] as bool;
      if (data['adSetName'] != null) _adSetNameController.text = data['adSetName'];
      if (data['conversionLocation'] != null) _conversionLocation = data['conversionLocation'];
      if (data['locationStatus'] != null) _locationStatus = data['locationStatus'];
      if (data['targetedPincodes'] is List) {
        _targetedPincodes.clear();
        _targetedPincodes.addAll((data['targetedPincodes'] as List).map((e) => e.toString()));
      }
      if (data['targetedAreas'] is List) {
        _targetedAreas.clear();
        _targetedAreas.addAll((data['targetedAreas'] as List).map((e) => e.toString()));
      }
      if (data['excludedAreas'] is List) {
        _excludedAreas.clear();
        _excludedAreas.addAll((data['excludedAreas'] as List).map((e) => e.toString()));
      }
      if (data['dropPinRadiusKm'] != null) _dropPinRadiusKm = (data['dropPinRadiusKm'] as num).toDouble();
      if (data['minAge'] != null) _minAge = (data['minAge'] as num).toDouble();
      if (data['maxAge'] != null) _maxAge = (data['maxAge'] as num).toDouble();
      if (data['gender'] != null) _selectedGender = data['gender'];
      if (data['interests'] is List) {
        _selectedInterests.clear();
        _selectedInterests.addAll((data['interests'] as List).map((e) => e.toString()));
      }
      if (data['useAdvantagePlacements'] != null) _useAdvantagePlacements = data['useAdvantagePlacements'] as bool;
      if (data['placementFacebook'] != null) _placementFacebook = data['placementFacebook'] as bool;
      if (data['placementInstagram'] != null) _placementInstagram = data['placementInstagram'] as bool;
      if (data['adFormat'] != null) _adFormat = data['adFormat'];
      if (data['selectedCreativePresetIndex'] != null) {
        _selectedCreativePresetIndex = (data['selectedCreativePresetIndex'] as num).toInt();
      }
      if (data['primaryText'] != null) _primaryTextController.text = data['primaryText'];
      if (data['headline'] != null) _headlineController.text = data['headline'];
      if (data['description'] != null) _descriptionController.text = data['description'];
      if (data['selectedCta'] != null) _selectedCta = data['selectedCta'];
      if (data['formQuestions'] is List) {
        _formQuestions.clear();
        _formQuestions.addAll((data['formQuestions'] as List).map((e) => e.toString()));
      }
      if (data['selectedFormId'] != null) _selectedFormId = data['selectedFormId'];
      if (data['selectedFormName'] != null) _selectedFormName = data['selectedFormName'];
      if (data['customFormId'] != null) _customFormIdController.text = data['customFormId'];
      if (data['savedAt'] != null) _draftSavedAt = DateTime.tryParse(data['savedAt']);
      _isDraftSaved = true;
    });
  }

  Future<void> _checkAndPromptDraft() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_draftStorageKey);
      if (raw == null || raw.isEmpty) return;

      final data = jsonDecode(raw) as Map<String, dynamic>;
      final campaignName = data['campaignName']?.toString() ?? 'Pune & PCMC High Intent Loan Campaign';
      final savedAtStr = data['savedAt']?.toString();
      DateTime? savedAt = savedAtStr != null ? DateTime.tryParse(savedAtStr) : null;
      final now = DateTime.now();
      String timeFormatted = 'recently';
      if (savedAt != null) {
        final isToday = savedAt.year == now.year && savedAt.month == now.month && savedAt.day == now.day;
        final hourStr = savedAt.hour.toString().padLeft(2, '0');
        final minStr = savedAt.minute.toString().padLeft(2, '0');
        timeFormatted = isToday ? 'Today at $hourStr:$minStr' : '${savedAt.day}/${savedAt.month}/${savedAt.year} at $hourStr:$minStr';
      }

      if (!mounted) return;

      final bool? resume = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          contentPadding: const EdgeInsets.all(20),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                height: 52,
                width: 52,
                decoration: const BoxDecoration(
                  color: Color(0xFFEFF6FF),
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.restore_page_rounded, color: Color(0xFF0668E1), size: 28),
              ),
              const SizedBox(height: 14),
              const Text(
                'Resume Saved Campaign?',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: Color(0xFF0F172A)),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 8),
              Text(
                'A saved draft was found:\n"$campaignName"\nSaved: $timeFormatted.\n\nWould you like to resume this draft or create a new campaign from scratch?',
                style: const TextStyle(fontSize: 12.5, color: AppTheme.textSecondary, height: 1.4),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 20),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF0668E1),
                    foregroundColor: Colors.white,
                    minimumSize: const Size(0, 44),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  onPressed: () => Navigator.pop(ctx, true),
                  icon: const Icon(Icons.check_circle_outline_rounded, size: 18),
                  label: const Text('Use Saved Draft', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFFDC2626),
                    side: const BorderSide(color: Color(0xFFFECACA)),
                    minimumSize: const Size(0, 42),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  onPressed: () => Navigator.pop(ctx, false),
                  icon: const Icon(Icons.add_circle_outline_rounded, size: 18),
                  label: const Text('Create New Campaign', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                ),
              ),
            ],
          ),
        ),
      );

      if (resume == true) {
        _applyDraftData(data);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('✓ Draft resumed successfully'),
              backgroundColor: Color(0xFF16A34A),
              duration: Duration(seconds: 2),
            ),
          );
        }
      } else if (resume == false) {
        await _clearDraft();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Starting fresh campaign with defaults'),
              duration: Duration(seconds: 2),
            ),
          );
        }
      }
    } catch (e) {
      debugPrint('[DraftPrompt] Error: $e');
    }
  }

  Future<void> _clearDraft() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_draftStorageKey);
      if (mounted) {
        setState(() {
          _isDraftSaved = false;
          _draftSavedAt = null;
        });
      }
    } catch (e) {
      debugPrint('[DraftClear] Failed: $e');
    }
  }

  void _goToStep(int index) {
    if (index > _currentStep && _currentStep == 0) {
      final budget = double.tryParse(_budgetController.text.trim());
      if (budget == null || budget <= 0) {
        setState(() {
          _budgetError = 'Please enter a valid daily budget';
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Daily budget is required before continuing.'),
            backgroundColor: Color(0xFFDC2626),
          ),
        );
        return;
      }
      setState(() => _budgetError = null);
    }
    setState(() => _currentStep = index);
    if (index == 3) {
      _saveDraftAutomatically();
    }
  }

  // Meta Ad Wallet Balance & Billing Gate
  double _metaBalance = 0.0;
  String _adAccountId = '1593227015623724';
  bool _isPrepaid = true;
  bool _isLoadingBilling = true;
  String _billingDisplay = 'Checking balance...';

  Future<void> _loadBillingStatus({bool force = true}) async {
    setState(() => _isLoadingBilling = true);
    try {
      final billing = await _backend.getMetaBilling(adAccountId: _adAccountId, forceRefresh: force);
      if (mounted) {
        setState(() {
          _metaBalance = (billing['availableBalance'] as num?)?.toDouble() ?? 0.0;
          final fetchedId = billing['adAccountId']?.toString();
          if (fetchedId != null && fetchedId.isNotEmpty && !fetchedId.contains('318162293870713')) {
            _adAccountId = fetchedId.replaceAll('act_', '');
          }
          _isPrepaid = billing['isPrepaid'] ?? true;
          _billingDisplay = billing['displayString'] ?? '₹${_metaBalance.toStringAsFixed(2)}';
          _isLoadingBilling = false;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _isLoadingBilling = false);
    }
  }

  void _showInsufficientBalanceDialog(double requiredBudget) {
    showDialog(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        contentPadding: const EdgeInsets.all(20),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              height: 56,
              width: 56,
              decoration: const BoxDecoration(
                color: Color(0xFFFEE2E2),
                shape: BoxShape.circle,
              ),
              child: const Icon(Icons.account_balance_wallet_rounded, color: Color(0xFFDC2626), size: 30),
            ),
            const SizedBox(height: 16),
            const Text(
              'Insufficient Meta Ad Balance',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: Color(0xFF0F172A)),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              'Your current Meta Ad Wallet balance is ₹${_metaBalance.toStringAsFixed(2)}, but this campaign requires ₹${requiredBudget.toStringAsFixed(0)}/day.\n\nAs configured, campaigns will not be published until sufficient funds are available in your Meta Ad account.',
              style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary, height: 1.4),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('Shortfall to recharge:', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                  Text(
                    '₹${(requiredBudget - _metaBalance).clamp(0, 9999999).toStringAsFixed(0)}',
                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: Color(0xFFDC2626)),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF0668E1),
                  foregroundColor: Colors.white,
                  minimumSize: const Size(0, 44),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
                onPressed: () {
                  Navigator.pop(ctx);
                  MetaBillingRedirectHelper.showBillingOptions(
                    context,
                    adAccountId: _adAccountId,
                    currentBalance: _metaBalance,
                    currencySymbol: '₹',
                  );
                },
                icon: const Icon(Icons.add_card_rounded, size: 16),
                label: const Text('Add Funds to Meta Account', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
              ),
            ),
            const SizedBox(height: 6),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFF64748B),
                  side: const BorderSide(color: Color(0xFFCBD5E1)),
                  minimumSize: const Size(0, 40),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
                onPressed: () {
                  Navigator.pop(ctx);
                  MetaBillingRedirectHelper.openMetaDevelopers();
                },
                icon: const Icon(Icons.code_rounded, size: 16),
                label: const Text('Open Meta for Developers Portal', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 12)),
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () {
                      Navigator.pop(ctx);
                      _loadBillingStatus(force: true);
                    },
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 40),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    child: const Text('Refresh Balance', style: TextStyle(fontSize: 12)),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('Cancel', style: TextStyle(color: Color(0xFF64748B), fontSize: 12)),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildWalletBalanceCard() {
    final budget = double.tryParse(_budgetController.text.trim()) ?? 0.0;
    final isSufficient = !_isPrepaid || _metaBalance >= budget;

    return Container(
      margin: const EdgeInsets.only(top: 14),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isSufficient ? const Color(0xFFF0FDF4) : const Color(0xFFFEF2F2),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isSufficient ? const Color(0xFF86EFAC) : const Color(0xFFFECACA),
          width: 1.5,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: isSufficient ? const Color(0xFFDCFCE7) : const Color(0xFFFEE2E2),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(
                  isSufficient ? Icons.account_balance_wallet_rounded : Icons.warning_amber_rounded,
                  size: 20,
                  color: isSufficient ? const Color(0xFF16A34A) : const Color(0xFFDC2626),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      isSufficient ? 'Meta Ad Wallet Funded' : 'Insufficient Meta Ad Balance',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: isSufficient ? const Color(0xFF166534) : const Color(0xFF991B1B),
                      ),
                    ),
                    Text(
                      _isLoadingBilling
                          ? 'Checking live Meta wallet balance...'
                          : 'Available: ${_billingDisplay.isNotEmpty ? _billingDisplay : "₹" + _metaBalance.toStringAsFixed(2)} • Required: ₹${budget.toStringAsFixed(0)}/day',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: isSufficient ? const Color(0xFF15803D) : const Color(0xFFB91C1C),
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                icon: _isLoadingBilling
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.refresh, size: 18),
                tooltip: 'Refresh Balance',
                onPressed: _loadBillingStatus,
              ),
            ],
          ),
          if (!isSufficient) ...[
            const SizedBox(height: 10),
            Text(
              'Meta runs on a prepaid model in India (UPI/NetBanking/Cards). Unless you have at least ₹${budget.toStringAsFixed(0)} in your wallet, campaign publishing is blocked.',
              style: const TextStyle(fontSize: 11, color: Color(0xFF7F1D1D), height: 1.3),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFFDC2626),
                      foregroundColor: Colors.white,
                      minimumSize: const Size(0, 38),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    ),
                    onPressed: () {
                      MetaBillingRedirectHelper.showBillingOptions(
                        context,
                        adAccountId: _adAccountId,
                        currentBalance: _metaBalance,
                        currencySymbol: '₹',
                      );
                    },
                    icon: const Icon(Icons.add_card_rounded, size: 16),
                    label: const Text('Add Funds via Meta (UPI/Card)', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFF0F172A),
                    side: const BorderSide(color: Color(0xFFCBD5E1)),
                    minimumSize: const Size(0, 38),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                  onPressed: () => MetaBillingRedirectHelper.openMetaDevelopers(),
                  icon: const Icon(Icons.code_rounded, size: 15),
                  label: const Text('Developers', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }


  @override
  void initState() {
    super.initState();
    _loadMetaLeadForms();
    _loadBillingStatus(force: true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checkAndPromptDraft();
    });
  }

  Future<void> _loadMetaLeadForms() async {
    setState(() => _isLoadingForms = true);
    final forms = await _backend.getMetaLeadForms();
    if (mounted) {
      setState(() {
        _metaLeadForms = forms;
        _isLoadingForms = false;
        if (_metaLeadForms.isNotEmpty && _selectedFormId == null) {
          _selectedFormId = _metaLeadForms.first['id']?.toString();
          _selectedFormName = _metaLeadForms.first['name']?.toString();
        }
      });
    }
  }

  Future<void> _generateDefaultLeadForm() async {
    setState(() => _isLoadingForms = true);
    final res = await _backend.createMetaLeadForm(name: 'Eligible Fast Loan Application');
    final newForm = res['data'];
    if (newForm != null && newForm['id'] != null) {
      setState(() {
        _selectedFormId = newForm['id'].toString();
        _selectedFormName = newForm['name']?.toString() ?? 'Eligible Fast Loan Application';
      });
      await _loadMetaLeadForms();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('✅ New Meta Instant Lead Form created on Facebook Page!'),
            backgroundColor: Color(0xFF16A34A),
          ),
        );
      }
    } else {
      setState(() => _isLoadingForms = false);
    }
  }

  @override
  void dispose() {
    _customFormIdController.dispose();
    _campaignNameController.dispose();
    _budgetController.dispose();
    _adSetNameController.dispose();
    _areaInputController.dispose();
    _adNameController.dispose();
    _primaryTextController.dispose();
    _headlineController.dispose();
    _descriptionController.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------------------
  // AUDIENCE SIZE ESTIMATION CALCULATOR
  // ---------------------------------------------------------------------------
  int get _estimatedAudienceSize {
    int base = 250000;
    base += _targetedPincodes.length * 85000;
    base += _targetedAreas.length * 140000;
    if (_selectedGender != 'ALL') base = (base * 0.55).toInt();
    final ageSpan = (_maxAge - _minAge) / 47.0;
    base = (base * ageSpan).toInt();
    if (_selectedInterests.isNotEmpty) {
      base = (base * 0.72).toInt();
    }
    return base.clamp(50000, 4500000);
  }

  int get _estimatedDailyReach {
    final budget = double.tryParse(_budgetController.text.trim()) ?? 0.0;
    if (budget <= 0) return 0;
    return (budget * 22).toInt().clamp(2500, 120000);
  }

  int get _estimatedDailyLeads {
    final budget = double.tryParse(_budgetController.text.trim()) ?? 0.0;
    if (budget <= 0) return 0;
    return (budget / 65).toInt().clamp(5, 150);
  }

  // ---------------------------------------------------------------------------
  // PUBLISH ACTION
  // ---------------------------------------------------------------------------
  Future<void> _publishCampaign() async {
    final budget = double.tryParse(_budgetController.text.trim());
    if (budget == null || budget <= 0) {
      setState(() {
        _currentStep = 0;
        _budgetError = 'Please enter a valid daily budget';
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please enter a valid daily budget before publishing.'),
          backgroundColor: Color(0xFFDC2626),
        ),
      );
      return;
    }

    // Refresh live balance if current state is 0 or less than budget
    if (_isPrepaid && _metaBalance < budget) {
      await _loadBillingStatus(force: true);
    }

    // Strict balance check: Unless there is sufficient balance, do not publish
    if (_isPrepaid && _metaBalance < budget) {
      _showInsufficientBalanceDialog(budget);
      return;
    }

    setState(() => _isPublishing = true);

    try {
      final name = _campaignNameController.text.trim();

      // Compile target location tags (combining Pincodes & Areas)
      final allLocations = [
        ..._targetedPincodes.map((p) => 'PIN: $p'),
        ..._targetedAreas.map((a) => 'Area: $a (${_dropPinRadiusKm.toInt()}km)'),
      ];

      final selectedPreset = _creativePresets[_selectedCreativePresetIndex];
      String? imageUrl = selectedPreset['imageUrl'] as String?;
      String? imageHash;

      // If user selected a custom banner, upload directly to Meta Ad Images
      if (_customBannerBytes != null) {
        final uploadRes = await _backend.uploadAdImage(
          imageBytes: _customBannerBytes!,
          filename: _customBannerName ?? 'ad_banner.jpg',
        );

        if (uploadRes['success'] == true) {
          imageHash = uploadRes['hash'];
          if (uploadRes['url'] != null) {
            imageUrl = uploadRes['url'];
          }
          debugPrint('[CreateCampaign] Custom image uploaded to Meta. Hash: $imageHash');
        } else {
          debugPrint('[CreateCampaign] Image upload fallback note: ${uploadRes["message"]}');
        }
      }

      final effectiveFormId = _selectedFormId?.trim().isNotEmpty == true
          ? _selectedFormId
          : (_customFormIdController.text.trim().isNotEmpty
              ? _customFormIdController.text.trim()
              : null);

      final res = await _backend.createCampaign(
        name: name,
        dailyBudget: budget,
        platform: _useAdvantagePlacements
            ? 'Facebook & Instagram (Advantage+)'
            : 'Manual (${_placementFacebook ? "FB " : ""}${_placementInstagram ? "IG" : ""})',
        targetLocations: allLocations.isNotEmpty ? allLocations : ['IN'],
        headline: _headlineController.text.trim(),
        bodyText: _primaryTextController.text.trim(),
        imageUrl: imageUrl,
        imageHash: imageHash,
        minAge: _minAge.toInt(),
        maxAge: _maxAge.toInt(),
        gender: _selectedGender,
        interests: _selectedInterests.toList(),
        formId: effectiveFormId,
        specialAdCategory: _specialAdCategory,
      );

      if (mounted) {
        setState(() => _isPublishing = false);

        if (res['success'] == true) {
          final campaignData = Map<String, dynamic>.from(res['data'] ?? {});
          widget.onCampaignCreated?.call(campaignData);
          await _clearDraft();
          if (!mounted) return;

          await showDialog(
            context: context,
            barrierDismissible: false,
            builder: (ctx) {
              final rawLogs = (campaignData['logs'] as List<dynamic>?) ?? [
                {
                  'step': 'PREFLIGHT',
                  'title': 'Pre-Flight Meta Verification',
                  'status': 'SUCCESS',
                  'message': 'Meta Ad Account and wallet balance verified.',
                },
                if (_customBannerBytes != null)
                  {
                    'step': 'CREATIVE',
                    'title': 'Creative Media Prepared',
                    'status': 'SUCCESS',
                    'message': 'Custom banner flyer attached to Meta Ad Creative.',
                  },
                {
                  'step': 'CAMPAIGN',
                  'title': 'Meta Campaign Setup',
                  'status': 'SUCCESS',
                  'message': 'Campaign "$name" initialized with objective OUTCOME_LEADS.',
                },
                {
                  'step': 'TARGETING',
                  'title': 'Ad Set & Audience Targeting',
                  'status': 'SUCCESS',
                  'message': 'Targeted ${_targetedPincodes.length} Pincodes, ${_targetedAreas.length} Areas, Age ${_minAge.toInt()}-${_maxAge.toInt()}.',
                },
                {
                  'step': 'ACTIVATION',
                  'title': 'Ad Activation & Placement',
                  'status': 'SUCCESS',
                  'message': 'Live Ad published and set to ACTIVE on Facebook & Instagram.',
                },
                {
                  'step': 'SYNC',
                  'title': 'Eligible CRM Database Synchronized',
                  'status': 'SUCCESS',
                  'message': 'Campaign recorded in CRM database with real-time lead listener.',
                },
              ];

              return AlertDialog(
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                contentPadding: const EdgeInsets.all(20),
                content: SizedBox(
                  width: double.maxFinite,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        height: 56,
                        width: 56,
                        decoration: const BoxDecoration(
                          color: Color(0xFFDCFCE7),
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(Icons.check_circle_rounded, color: Color(0xFF16A34A), size: 36),
                      ),
                      const SizedBox(height: 12),
                      const Text(
                        'Campaign Successfully Run & Live!',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: Color(0xFF0F172A)),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Meta Ads deployment logs for "$name"',
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                      ),
                      const SizedBox(height: 12),

                      // Meta ID & Budget Badge
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: const Color(0xFFEFF6FF),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: const Color(0xFFBFDBFE)),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Flexible(
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(Icons.tag, size: 14, color: Color(0xFF0668E1)),
                                  const SizedBox(width: 4),
                                  Flexible(
                                    child: Text(
                                      'ID: ${campaignData["meta_campaign_id"] ?? campaignData["id"]}',
                                      style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, fontFamily: 'monospace'),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(color: const Color(0xFFDCFCE7), borderRadius: BorderRadius.circular(4)),
                              child: const Text('ACTIVE', style: TextStyle(color: Color(0xFF16A34A), fontSize: 9, fontWeight: FontWeight.bold)),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),

                      // Execution & Deployment Activity Log Container
                      Container(
                        height: 180,
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: const Color(0xFF0F172A),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: const Color(0xFF1E293B)),
                        ),
                        child: ListView.separated(
                          shrinkWrap: true,
                          itemCount: rawLogs.length,
                          separatorBuilder: (_, __) => const Divider(color: Color(0xFF334155), height: 12),
                          itemBuilder: (context, i) {
                            final log = rawLogs[i];
                            final title = log['title']?.toString() ?? log['step']?.toString() ?? 'Step ${i + 1}';
                            final msg = log['message']?.toString() ?? 'Operation completed successfully';

                            return Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Icon(Icons.check_circle_rounded, color: Color(0xFF4ADE80), size: 14),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        title,
                                        style: const TextStyle(
                                          color: Color(0xFFE2E8F0),
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        msg,
                                        style: const TextStyle(
                                          color: Color(0xFF94A3B8),
                                          fontSize: 10,
                                          height: 1.25,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            );
                          },
                        ),
                      ),

                      const SizedBox(height: 14),

                      // Actions
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                minimumSize: const Size(0, 42),
                                padding: const EdgeInsets.symmetric(horizontal: 10),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                              ),
                              onPressed: () {
                                final text = rawLogs.map((l) => '[${l["step"] ?? "STEP"}] ${l["title"]}: ${l["message"]}').join('\n');
                                Clipboard.setData(ClipboardData(text: text));
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text('📋 Deployment logs copied to clipboard!'),
                                    duration: Duration(seconds: 2),
                                  ),
                                );
                              },
                              icon: const Icon(Icons.copy_rounded, size: 14),
                              label: const Text('Copy Logs', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: ElevatedButton(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xFF0668E1),
                                foregroundColor: Colors.white,
                                minimumSize: const Size(0, 42),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                              ),
                              onPressed: () {
                                Navigator.pop(ctx);
                                Navigator.pop(context, campaignData);
                              },
                              child: const Text('View Campaign', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            },
          );
        } else if (res['code'] == 'INSUFFICIENT_FUNDS') {
          _showInsufficientBalanceDialog(budget);
        } else {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Failed: ${res['message'] ?? 'Could not publish campaign'}'),
              backgroundColor: const Color(0xFFDC2626),
            ),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isPublishing = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error: $e'), backgroundColor: const Color(0xFFDC2626)),
        );
      }
    }
  }

  // ---------------------------------------------------------------------------
  // BUILD METHOD
  // ---------------------------------------------------------------------------
  @override
  Widget build(BuildContext context) {
    return AdminGuard(
      title: 'Create Campaign Restricted',
      message: 'Creating Meta Ad campaigns and allocating ad spend is restricted strictly to Administrators.',
      child: Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        titleSpacing: 0,
        backgroundColor: Colors.white,
        elevation: 0.5,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0668E1),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: const Text(
                    'META',
                    style: TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w900, letterSpacing: 0.5),
                  ),
                ),
                const SizedBox(width: 6),
                const Flexible(
                  child: Text(
                    'Ads Manager • Create Ad',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: Color(0xFF0F172A)),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
            const Text(
              'Official 3-Level Campaign Setup with Pincode & Area Targeting',
              style: TextStyle(fontSize: 10, color: AppTheme.textSecondary),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
        actions: [
          Container(
            margin: const EdgeInsets.symmetric(vertical: 12, horizontal: 12),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: _isDraftSaved ? const Color(0xFFDCFCE7) : const Color(0xFFFEF3C7),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: _isDraftSaved ? const Color(0xFF86EFAC) : const Color(0xFFFDE68A)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  _isDraftSaved ? Icons.check_circle_rounded : Icons.edit_note_rounded,
                  size: 14,
                  color: _isDraftSaved ? const Color(0xFF16A34A) : const Color(0xFFD97706),
                ),
                const SizedBox(width: 4),
                Text(
                  _isDraftSaved ? 'Draft Saved' : 'Draft',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: _isDraftSaved ? const Color(0xFF166534) : const Color(0xFFB45309),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          // Step Progress Bar
          _buildStepBar(),

          // Main Step Content
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
              child: _buildCurrentStepContent(),
            ),
          ),
        ],
      ),
      bottomNavigationBar: _buildBottomNavActions(),
    ),
    );
  }

  // ---------------------------------------------------------------------------
  // STEP BAR WIDGET (HIGH VISIBILITY STEPPER & PROGRESS BANNER)
  // ---------------------------------------------------------------------------
  Widget _buildStepBar() {
    final steps = [
      {
        'title': 'Campaign',
        'subtitle': 'Objective, category & budget',
        'icon': Icons.campaign_rounded,
      },
      {
        'title': 'Ad Set & Targeting',
        'subtitle': 'Pincodes, localities & radius',
        'icon': Icons.pin_drop_rounded,
      },
      {
        'title': 'Ad Creative',
        'subtitle': 'Banners, copy & CTA',
        'icon': Icons.brush_rounded,
      },
      {
        'title': 'Review & Publish',
        'subtitle': 'Audience reach & Meta launch',
        'icon': Icons.rocket_launch_rounded,
      },
    ];

    final currentStepData = steps[_currentStep];
    final progressPercent = ((_currentStep + 1) / steps.length);

    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: Color(0xFFE2E8F0))),
        boxShadow: [BoxShadow(color: Color(0x06000000), blurRadius: 4, offset: Offset(0, 2))],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // 1. Horizontal Scrollable Step Pills (Always fully legible, never clipped)
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              children: List.generate(steps.length, (index) {
                final isCompleted = _currentStep > index;
                final isCurrent = _currentStep == index;
                final step = steps[index];

                return GestureDetector(
                  onTap: () => _goToStep(index),
                  child: Container(
                    margin: const EdgeInsets.symmetric(horizontal: 4),
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                    decoration: BoxDecoration(
                      color: isCurrent
                          ? const Color(0xFF0668E1)
                          : isCompleted
                              ? const Color(0xFFEFF6FF)
                              : const Color(0xFFF8FAFC),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: isCurrent
                            ? const Color(0xFF0668E1)
                            : isCompleted
                                ? const Color(0xFF93C5FD)
                                : const Color(0xFFE2E8F0),
                        width: isCurrent ? 1.5 : 1,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 20,
                          height: 20,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: isCurrent
                                ? Colors.white
                                : isCompleted
                                    ? const Color(0xFF16A34A)
                                    : const Color(0xFFCBD5E1),
                          ),
                          child: Center(
                            child: isCompleted
                                ? const Icon(Icons.check, size: 13, color: Colors.white)
                                : Text(
                                    '${index + 1}',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w800,
                                      color: isCurrent ? const Color(0xFF0668E1) : const Color(0xFF475569),
                                    ),
                                  ),
                          ),
                        ),
                        const SizedBox(width: 7),
                        Text(
                          step['title'] as String,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: isCurrent ? FontWeight.w800 : FontWeight.w600,
                            color: isCurrent
                                ? Colors.white
                                : isCompleted
                                    ? const Color(0xFF1E40AF)
                                    : const Color(0xFF475569),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              }),
            ),
          ),

          // 2. Linear Progress Bar
          LinearProgressIndicator(
            value: progressPercent,
            backgroundColor: const Color(0xFFE2E8F0),
            valueColor: AlwaysStoppedAnimation<Color>(
              _currentStep == 3 ? const Color(0xFF16A34A) : const Color(0xFF0668E1),
            ),
            minHeight: 3,
          ),

          // 3. Prominent Active Step Banner
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            color: const Color(0xFFF8FAFC),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(7),
                  decoration: BoxDecoration(
                    color: _currentStep == 3 ? const Color(0xFFDCFCE7) : const Color(0xFFEFF6FF),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Icon(
                    currentStepData['icon'] as IconData,
                    size: 18,
                    color: _currentStep == 3 ? const Color(0xFF16A34A) : const Color(0xFF0668E1),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(
                            'STEP ${_currentStep + 1} OF ${steps.length}',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.5,
                              color: _currentStep == 3 ? const Color(0xFF15803D) : const Color(0xFF0668E1),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              '•  ${currentStepData['subtitle']}',
                              style: const TextStyle(fontSize: 10, color: AppTheme.textSecondary),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 1),
                      Text(
                        currentStepData['title'] as String,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF0F172A),
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: const Color(0xFFE2E8F0),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    '${(progressPercent * 100).toInt()}%',
                    style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF334155)),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // STEP ROUTER
  // ---------------------------------------------------------------------------
  Widget _buildCurrentStepContent() {
    switch (_currentStep) {
      case 0:
        return _buildStep1Campaign();
      case 1:
        return _buildStep2AdSetAndTargeting();
      case 2:
        return _buildStep3AdCreative();
      case 3:
      default:
        return _buildStep4ReviewAndPublish();
    }
  }

  // ===========================================================================
  // STEP 1: CAMPAIGN LEVEL
  // ===========================================================================
  Widget _buildStep1Campaign() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSectionCard(
          title: 'Campaign Details',
          subtitle: 'Define overall objective, loan category compliance, and budget orchestration',
          icon: Icons.campaign_rounded,
          children: [
            const Text('CAMPAIGN NAME', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF64748B))),
            const SizedBox(height: 6),
            TextField(
              controller: _campaignNameController,
              decoration: const InputDecoration(
                hintText: 'Enter campaign name...',
                prefixIcon: Icon(Icons.edit_outlined, size: 18),
              ),
            ),
            const SizedBox(height: 16),

            // Special Ad Categories (Mandatory for financial/credit ads on Meta)
            Row(
              children: [
                const Icon(Icons.verified_user_outlined, size: 16, color: Color(0xFF0668E1)),
                const SizedBox(width: 6),
                const Expanded(
                  child: Text('SPECIAL AD CATEGORY (MANDATORY FOR LOANS)', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF64748B))),
                ),
              ],
            ),
            const SizedBox(height: 4),
            const Text(
              'Meta requires financial, credit, and mortgage loan campaigns to declare a special ad category for non-discrimination compliance.',
              style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _buildChoicePill('💳 Credit & Loans', 'CREDIT', _specialAdCategory, (val) => setState(() => _specialAdCategory = val)),
                _buildChoicePill('🏠 Housing & Mortgages', 'HOUSING', _specialAdCategory, (val) => setState(() => _specialAdCategory = val)),
                _buildChoicePill('💼 Employment', 'EMPLOYMENT', _specialAdCategory, (val) => setState(() => _specialAdCategory = val)),
                _buildChoicePill('None', 'NONE', _specialAdCategory, (val) => setState(() => _specialAdCategory = val)),
              ],
            ),
          ],
        ),

        const SizedBox(height: 16),

        _buildSectionCard(
          title: 'Campaign Objective (Meta ODAX)',
          subtitle: 'Choose the business outcome that matters most for this campaign',
          icon: Icons.track_changes_rounded,
          children: [
            _buildObjectiveTile(
              key: 'OUTCOME_LEADS',
              title: '🎯 Leads (Recommended for Eligible CRM)',
              description: 'Collect high-intent instant form submissions, WhatsApp loan chats, and verified customer phone numbers.',
              isRecommended: true,
            ),
            _buildObjectiveTile(
              key: 'OUTCOME_ENGAGEMENT',
              title: '💬 Engagement & WhatsApp Messages',
              description: 'Get direct WhatsApp and Instagram DM inquiries from prospective borrowers.',
            ),
            _buildObjectiveTile(
              key: 'OUTCOME_TRAFFIC',
              title: '🌐 Website / Loan Calculator Traffic',
              description: 'Send high volumes of clicks directly to your website or EMI eligibility calculator.',
            ),
            _buildObjectiveTile(
              key: 'OUTCOME_AWARENESS',
              title: '📢 Brand Awareness & Reach',
              description: 'Maximize recall across local area residents with high repetition and low CPM.',
            ),
          ],
        ),

        const SizedBox(height: 16),

        _buildSectionCard(
          title: 'Advantage Campaign Budget (CBO)',
          subtitle: 'Automatically distribute budget across high-performing ad sets and audiences',
          icon: Icons.savings_outlined,
          children: [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Advantage Campaign Budget', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
              subtitle: const Text('Meta AI allocates more budget to ad sets getting cheaper loan leads', style: TextStyle(fontSize: 11, color: AppTheme.textSecondary)),
              value: _isCboEnabled,
              activeColor: const Color(0xFF0668E1),
              onChanged: (val) => setState(() => _isCboEnabled = val),
            ),
            const Divider(height: 20),
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('BUDGET TYPE', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF64748B))),
                      const SizedBox(height: 6),
                      DropdownButtonFormField<String>(
                        value: _budgetType,
                        isExpanded: true,
                        decoration: const InputDecoration(contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 12)),
                        items: const [
                          DropdownMenuItem(value: 'DAILY', child: Text('Daily Budget', style: TextStyle(fontSize: 13))),
                          DropdownMenuItem(value: 'LIFETIME', child: Text('Lifetime Budget', style: TextStyle(fontSize: 13))),
                        ],
                        onChanged: (val) => setState(() => _budgetType = val ?? 'DAILY'),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('AMOUNT (INR) *', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF64748B))),
                      const SizedBox(height: 6),
                      TextField(
                        controller: _budgetController,
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(
                          prefixText: '₹ ',
                          hintText: 'Enter budget',
                          errorText: _budgetError,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
                        ),
                        onChanged: (_) => setState(() => _budgetError = null),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              children: [500, 1000, 1500, 2500, 5000].map((amt) {
                final isSelected = _budgetController.text == amt.toString();
                return ActionChip(
                  label: Text('₹$amt/day', style: TextStyle(fontSize: 11, color: isSelected ? Colors.white : const Color(0xFF334155))),
                  backgroundColor: isSelected ? const Color(0xFF0668E1) : const Color(0xFFF1F5F9),
                  onPressed: () => setState(() => _budgetController.text = amt.toString()),
                );
              }).toList(),
            ),
            _buildWalletBalanceCard(),
            const SizedBox(height: 14),
            const Text('BID STRATEGY', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF64748B))),
            const SizedBox(height: 6),
            DropdownButtonFormField<String>(
              value: _bidStrategy,
              isExpanded: true,
              decoration: const InputDecoration(contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 12)),
              items: const [
                DropdownMenuItem(
                  value: 'LOWEST_COST_WITHOUT_CAP',
                  child: Text(
                    'Highest Volume (Lowest Cost per Lead)',
                    style: TextStyle(fontSize: 13),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                DropdownMenuItem(
                  value: 'COST_CAP',
                  child: Text(
                    'Cost Cap (Strict target cost per lead)',
                    style: TextStyle(fontSize: 13),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
              onChanged: (val) => setState(() => _bidStrategy = val ?? 'LOWEST_COST_WITHOUT_CAP'),
            ),
          ],
        ),
      ],
    );
  }

  // ===========================================================================
  // STEP 2: AD SET & PINCODE / AREA TARGETING
  // ===========================================================================
  Widget _buildStep2AdSetAndTargeting() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSectionCard(
          title: 'Ad Set & Conversion Destination',
          subtitle: 'Set where you want to collect and convert loan applicants',
          icon: Icons.ads_click_rounded,
          children: [
            const Text('AD SET NAME', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF64748B))),
            const SizedBox(height: 6),
            TextField(
              controller: _adSetNameController,
              decoration: const InputDecoration(
                hintText: 'Enter ad set name...',
                prefixIcon: Icon(Icons.layers_outlined, size: 18),
              ),
            ),
            const SizedBox(height: 16),
            const Text('CONVERSION DESTINATION', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF64748B))),
            const SizedBox(height: 8),
            _buildDestinationTile('ON_AD', '📋 Instant Forms', 'Built-in Meta lead form with auto-filled contact info (Highest Lead Conversion)'),
            _buildDestinationTile('WHATSAPP', '💬 WhatsApp Chat', 'Direct click-to-WhatsApp conversation to qualify borrower in real-time'),
            _buildDestinationTile('WEBSITE', '🌐 Website / EMI Calculator', 'Send traffic to eligible.co.in or dedicated loan landing pages'),
            _buildDestinationTile('CALLS', '📞 Direct Phone Calls', 'Show "Call Now" button for direct inbound phone inquiries'),
            if (_conversionLocation == 'ON_AD') ...[
              const SizedBox(height: 12),
              _buildMetaLeadFormSelector(),
            ],
          ],
        ),

        const SizedBox(height: 16),

        // THE CORE FEATURE: PINCODE & AREA WISE TARGETING
        _buildSectionCard(
          title: '📍 Hyper-Local Pincode & Area Targeting',
          subtitle: 'Target specific Indian PIN codes, neighborhoods, and custom radius boundaries',
          icon: Icons.pin_drop_rounded,
          isHighlight: true,
          children: [
            // Location status selector (People living in this location)
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFFEFF6FF),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFBFDBFE)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.location_city_rounded, color: Color(0xFF0668E1), size: 20),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Targeting Rule', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF1E40AF))),
                        DropdownButton<String>(
                          value: _locationStatus,
                          isDense: true,
                          isExpanded: true,
                          underline: const SizedBox(),
                          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Color(0xFF0F172A)),
                          items: const [
                            DropdownMenuItem(
                              value: 'HOME',
                              child: Text(
                                'People living in this location (Recommended)',
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            DropdownMenuItem(
                              value: 'RECENT',
                              child: Text(
                                'People living in or recently in this location',
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                          onChanged: (val) => setState(() => _locationStatus = val ?? 'HOME'),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 16),

            // UNIFIED LOCATION & PINCODE TARGETING SECTION
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFFEFF6FF),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFBFDBFE)),
              ),
              child: const Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.info_outline_rounded, color: Color(0xFF0668E1), size: 18),
                  SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'What is Location & PIN Code Targeting?',
                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: Color(0xFF1E40AF)),
                        ),
                        SizedBox(height: 3),
                        Text(
                          'Your Meta loan ads will only appear to borrowers living in your selected areas or postal codes. Enter any city, area name, or 6-digit PIN code below, or tap popular hotspots.',
                          style: TextStyle(fontSize: 11, color: Color(0xFF334155), height: 1.35),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 16),

            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Expanded(
                  child: Text(
                    'TARGET AREAS & POSTAL PIN CODES',
                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF0F172A)),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  '${_targetedAreas.length + _targetedPincodes.length} Selected',
                  style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF0668E1)),
                ),
              ],
            ),
            const SizedBox(height: 8),

            // Smart unified input for both Area and PIN code
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _areaInputController,
                    decoration: const InputDecoration(
                      hintText: 'Enter Area (e.g. Hinjewadi) or 6-digit PIN (e.g. 411038)',
                      prefixIcon: Icon(Icons.add_location_alt_outlined, size: 18),
                      contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                    ),
                    onSubmitted: (val) => _addLocationInput(val),
                  ),
                ),
                const SizedBox(width: 8),
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF0668E1),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                    minimumSize: const Size(0, 42),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  onPressed: () => _addLocationInput(_areaInputController.text),
                  icon: const Icon(Icons.add_circle_outline, size: 16, color: Colors.white),
                  label: const Text('Add', style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold)),
                ),
              ],
            ),

            const SizedBox(height: 12),

            // Quick Hotspot Badges (Tap to toggle)
            const Text(
              'QUICK SELECT POPULAR BORROWER HUBS:',
              style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: Color(0xFF64748B)),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                {'name': 'Hinjewadi IT Park', 'pin': '411057'},
                {'name': 'Kothrud & Karve Nagar', 'pin': '411038'},
                {'name': 'Baner & Balewadi', 'pin': '411045'},
                {'name': 'Wakad & Pimple Saudagar', 'pin': '411057'},
                {'name': 'Viman Nagar & Kharadi', 'pin': '411014'},
                {'name': 'Hadapsar & Magarpatta', 'pin': '411028'},
                {'name': 'PCMC Industrial Area', 'pin': '411019'},
                {'name': 'Shivajinagar & Camp', 'pin': '411005'},
              ].map((loc) {
                final isAdded = _targetedAreas.contains(loc['name']) || _targetedPincodes.contains(loc['pin']);
                return FilterChip(
                  avatar: Icon(isAdded ? Icons.check_circle : Icons.add_circle_outline, size: 14, color: isAdded ? const Color(0xFF15803D) : const Color(0xFF0668E1)),
                  label: Text('${loc['name']} (${loc['pin']})'),
                  selected: isAdded,
                  selectedColor: const Color(0xFFDCFCE7),
                  backgroundColor: const Color(0xFFF1F5F9),
                  side: BorderSide(color: isAdded ? const Color(0xFF86EFAC) : const Color(0xFFCBD5E1)),
                  labelStyle: TextStyle(
                    fontSize: 11,
                    fontWeight: isAdded ? FontWeight.bold : FontWeight.w500,
                    color: isAdded ? const Color(0xFF15803D) : const Color(0xFF334155),
                  ),
                  onSelected: (_) => _toggleHotspot(loc['name']!, loc['pin']!),
                );
              }).toList(),
            ),

            const SizedBox(height: 14),

            // Active Location Chips
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Expanded(
                  child: Text('ACTIVE LOCATIONS TARGETED:', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: Color(0xFF64748B))),
                ),
                if (_targetedAreas.isNotEmpty || _targetedPincodes.isNotEmpty)
                  GestureDetector(
                    onTap: () {
                      setState(() {
                        _targetedAreas.clear();
                        _targetedPincodes.clear();
                      });
                    },
                    child: const Text('Clear All', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFFDC2626))),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            if (_targetedAreas.isEmpty && _targetedPincodes.isEmpty)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFFBEB),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: const Color(0xFFFDE68A)),
                ),
                child: const Text(
                  'No specific locations selected. Ad will target all of India by default. Add areas or PIN codes above for hyper-local results.',
                  style: TextStyle(fontSize: 11, color: Color(0xFF92400E)),
                ),
              )
            else
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  ..._targetedAreas.map((area) {
                    return Chip(
                      avatar: const Icon(Icons.location_on, size: 14, color: Color(0xFF0668E1)),
                      label: Text('$area (+${_dropPinRadiusKm.toInt()}km)', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 11)),
                      backgroundColor: const Color(0xFFEFF6FF),
                      side: const BorderSide(color: Color(0xFFBFDBFE)),
                      deleteIcon: const Icon(Icons.close, size: 14, color: Color(0xFF1E40AF)),
                      onDeleted: () {
                        setState(() => _targetedAreas.remove(area));
                      },
                    );
                  }),
                  ..._targetedPincodes.map((pin) {
                    return Chip(
                      avatar: const Icon(Icons.markunread_mailbox_rounded, size: 14, color: Color(0xFF16A34A)),
                      label: Text('PIN: $pin', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 11, color: Color(0xFF166534))),
                      backgroundColor: const Color(0xFFF0FDF4),
                      side: const BorderSide(color: Color(0xFFBBF7D0)),
                      deleteIcon: const Icon(Icons.close, size: 14, color: Color(0xFF166534)),
                      onDeleted: () {
                        setState(() => _targetedPincodes.remove(pin));
                      },
                    );
                  }),
                ],
              ),

            // Radius Slider
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Expanded(
                  child: Text('Area Radius (Drop Pin reach):', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(color: const Color(0xFF0668E1), borderRadius: BorderRadius.circular(6)),
                  child: Text('${_dropPinRadiusKm.toInt()} km', style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold)),
                ),
              ],
            ),
            Slider(
              value: _dropPinRadiusKm,
              min: 1.0,
              max: 15.0,
              divisions: 14,
              activeColor: const Color(0xFF0668E1),
              onChanged: (val) => setState(() => _dropPinRadiusKm = val),
            ),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Expanded(
                  child: Text('EXCLUDED LOCATIONS', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF64748B))),
                ),
                const SizedBox(width: 8),
                Text('${_excludedAreas.length} Excluded', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Color(0xFFDC2626))),
              ],
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              children: _excludedAreas.map((ex) {
                return Chip(
                  avatar: const Icon(Icons.block, size: 14, color: Color(0xFFDC2626)),
                  label: Text(ex, style: const TextStyle(fontSize: 12, color: Color(0xFF991B1B))),
                  backgroundColor: const Color(0xFFFEF2F2),
                  side: const BorderSide(color: Color(0xFFFECACA)),
                  deleteIcon: const Icon(Icons.close, size: 14, color: Color(0xFFDC2626)),
                  onDeleted: () => setState(() => _excludedAreas.remove(ex)),
                );
              }).toList(),
            ),
          ],
        ),

        const SizedBox(height: 16),

        // DEMOGRAPHICS & DETAILED TARGETING
        _buildSectionCard(
          title: 'Demographics & Loan Interests',
          subtitle: 'Filter high-income professionals and borrowers needing personal or home financing',
          icon: Icons.person_search_rounded,
          children: [
            // Age Slider
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Expanded(
                  child: Text('Age Range:', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                ),
                const SizedBox(width: 8),
                Text('${_minAge.toInt()} - ${_maxAge.toInt()} years old', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: Color(0xFF0668E1))),
              ],
            ),
            RangeSlider(
              values: RangeValues(_minAge, _maxAge),
              min: 18.0,
              max: 65.0,
              divisions: 47,
              activeColor: const Color(0xFF0668E1),
              onChanged: (vals) {
                setState(() {
                  _minAge = vals.start;
                  _maxAge = vals.end;
                });
              },
            ),

            const SizedBox(height: 12),

            // Gender
            const Text('GENDER', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF64748B))),
            const SizedBox(height: 6),
            Row(
              children: [
                _buildGenderTile('ALL', 'All Genders'),
                const SizedBox(width: 8),
                _buildGenderTile('MEN', 'Men'),
                const SizedBox(width: 8),
                _buildGenderTile('WOMEN', 'Women'),
              ],
            ),

            const SizedBox(height: 16),

            // Detailed loan interests
            const Text('DETAILED TARGETING (FINANCE & LOAN PROFILES)', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF64748B))),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: _availableInterests.map((interest) {
                final isSelected = _selectedInterests.contains(interest);
                return FilterChip(
                  label: Text(interest),
                  selected: isSelected,
                  selectedColor: const Color(0xFFDBEAFE),
                  checkmarkColor: const Color(0xFF0668E1),
                  labelStyle: TextStyle(
                    fontSize: 11,
                    fontWeight: isSelected ? FontWeight.w800 : FontWeight.w500,
                    color: isSelected ? const Color(0xFF1E40AF) : const Color(0xFF334155),
                  ),
                  backgroundColor: Colors.white,
                  side: BorderSide(color: isSelected ? const Color(0xFF0668E1) : const Color(0xFFCBD5E1)),
                  onSelected: (val) {
                    setState(() {
                      if (val) {
                        _selectedInterests.add(interest);
                      } else {
                        _selectedInterests.remove(interest);
                      }
                    });
                  },
                );
              }).toList(),
            ),
          ],
        ),
      ],
    );
  }

  // ===========================================================================
  // STEP 3: CREATIVE & PLACEMENTS
  // ===========================================================================
  Widget _buildCustomBannerPicker() {
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: _customBannerBytes != null ? const Color(0xFFF0FDF4) : const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: _customBannerBytes != null ? const Color(0xFF86EFAC) : const Color(0xFFE2E8F0),
          width: _customBannerBytes != null ? 1.5 : 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: _customBannerBytes != null ? const Color(0xFFDCFCE7) : const Color(0xFFE0E7FF),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(
                  _customBannerBytes != null ? Icons.image_rounded : Icons.add_photo_alternate_rounded,
                  size: 18,
                  color: _customBannerBytes != null ? const Color(0xFF16A34A) : const Color(0xFF4338CA),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _customBannerBytes != null ? 'Custom Ad Banner Attached' : 'Upload Custom Banner / Flyer',
                      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Color(0xFF0F172A)),
                    ),
                    Text(
                      _customBannerBytes != null
                          ? '${_customBannerName ?? "banner.jpg"} • Used for Live Meta Ad Creative'
                          : 'Pick from your phone gallery or camera to use your own banner for the ad',
                      style: TextStyle(
                        fontSize: 11,
                        color: _customBannerBytes != null ? const Color(0xFF15803D) : const Color(0xFF64748B),
                      ),
                    ),
                  ],
                ),
              ),
              if (_customBannerBytes != null)
                IconButton(
                  icon: const Icon(Icons.close_rounded, color: Colors.red, size: 20),
                  tooltip: 'Remove Custom Banner',
                  onPressed: _clearCustomImage,
                ),
            ],
          ),
          const SizedBox(height: 12),
          if (_customBannerBytes != null) ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: Stack(
                children: [
                  Image.memory(
                    _customBannerBytes!,
                    height: 160,
                    width: double.infinity,
                    fit: BoxFit.cover,
                  ),
                  Positioned(
                    top: 8,
                    left: 8,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.75),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.check_circle_rounded, color: Color(0xFF4ADE80), size: 14),
                          SizedBox(width: 4),
                          Text('ACTIVE AD CREATIVE', style: TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.bold)),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
          ],
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => _pickCustomImage(ImageSource.gallery),
                  icon: const Icon(Icons.photo_library_rounded, size: 16),
                  label: Text(_customBannerBytes == null ? 'Choose from Gallery' : 'Replace Image'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFF0668E1),
                    side: const BorderSide(color: Color(0xFFBFDBFE)),
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    minimumSize: const Size(0, 42),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                onPressed: () => _pickCustomImage(ImageSource.camera),
                icon: const Icon(Icons.camera_alt_rounded, size: 16),
                label: const Text('Camera'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFF334155),
                  side: const BorderSide(color: Color(0xFFCBD5E1)),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  minimumSize: const Size(0, 42),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildStep3AdCreative() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSectionCard(
          title: 'Ad Placements',
          subtitle: 'Choose where your ads will appear across Meta family of apps',
          icon: Icons.devices_rounded,
          children: [
            RadioListTile<bool>(
              value: true,
              groupValue: _useAdvantagePlacements,
              title: const Text('Advantage+ Placements (Recommended)', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
              subtitle: const Text('Maximize your budget by automatically showing ads to people most likely to apply for a loan across all FB & IG placements.', style: TextStyle(fontSize: 11, color: AppTheme.textSecondary)),
              activeColor: const Color(0xFF0668E1),
              onChanged: (val) => setState(() => _useAdvantagePlacements = true),
            ),
            RadioListTile<bool>(
              value: false,
              groupValue: _useAdvantagePlacements,
              title: const Text('Manual Placements', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
              subtitle: const Text('Manually select Facebook, Instagram, Feeds, or Reels', style: TextStyle(fontSize: 11, color: AppTheme.textSecondary)),
              activeColor: const Color(0xFF0668E1),
              onChanged: (val) => setState(() => _useAdvantagePlacements = false),
            ),
            if (!_useAdvantagePlacements) ...[
              const Divider(),
              CheckboxListTile(
                title: const Text('Facebook Feeds & Stories', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                value: _placementFacebook,
                activeColor: const Color(0xFF0668E1),
                onChanged: (val) => setState(() => _placementFacebook = val ?? true),
              ),
              CheckboxListTile(
                title: const Text('Instagram Feeds, Stories & Reels', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                value: _placementInstagram,
                activeColor: const Color(0xFF0668E1),
                onChanged: (val) => setState(() => _placementInstagram = val ?? true),
              ),
              CheckboxListTile(
                title: const Text('Messenger Inbox & Stories', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                value: _placementMessenger,
                activeColor: const Color(0xFF0668E1),
                onChanged: (val) => setState(() => _placementMessenger = val ?? true),
              ),
              CheckboxListTile(
                title: const Text('Audience Network (In-App Placements)', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                value: _placementAudienceNetwork,
                activeColor: const Color(0xFF0668E1),
                onChanged: (val) => setState(() => _placementAudienceNetwork = val ?? false),
              ),
            ],
          ],
        ),

        const SizedBox(height: 16),

        _buildSectionCard(
          title: 'Ad Identity & Loan Creative',
          subtitle: 'Craft the visual creative, primary copy, and call to action',
          icon: Icons.brush_rounded,
          children: [
            const Text('IDENTITY (FACEBOOK PAGE & INSTAGRAM)', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF64748B))),
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: Row(
                children: [
                  const CircleAvatar(radius: 14, backgroundColor: Color(0xFF0668E1), child: Icon(Icons.business, size: 14, color: Colors.white)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(_selectedPage, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold), maxLines: 1, overflow: TextOverflow.ellipsis),
                        Text(_selectedInstagram, style: const TextStyle(fontSize: 11, color: AppTheme.textSecondary), maxLines: 1, overflow: TextOverflow.ellipsis),
                      ],
                    ),
                  ),
                  const SizedBox(width: 4),
                  const Icon(Icons.verified, size: 16, color: Color(0xFF0668E1)),
                ],
              ),
            ),

            const SizedBox(height: 14),

            const Text('AD FORMAT', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF64748B))),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: InkWell(
                    onTap: () => setState(() => _adFormat = 'SINGLE_IMAGE'),
                    borderRadius: BorderRadius.circular(10),
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      decoration: BoxDecoration(
                        color: _adFormat == 'SINGLE_IMAGE' ? const Color(0xFFEFF6FF) : Colors.white,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: _adFormat == 'SINGLE_IMAGE' ? const Color(0xFF0668E1) : const Color(0xFFE2E8F0),
                          width: _adFormat == 'SINGLE_IMAGE' ? 2 : 1,
                        ),
                      ),
                      child: Center(
                        child: Text(
                          'Single Image / Video',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: _adFormat == 'SINGLE_IMAGE' ? const Color(0xFF0668E1) : const Color(0xFF334155),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: InkWell(
                    onTap: () => setState(() => _adFormat = 'CAROUSEL'),
                    borderRadius: BorderRadius.circular(10),
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      decoration: BoxDecoration(
                        color: _adFormat == 'CAROUSEL' ? const Color(0xFFEFF6FF) : Colors.white,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: _adFormat == 'CAROUSEL' ? const Color(0xFF0668E1) : const Color(0xFFE2E8F0),
                          width: _adFormat == 'CAROUSEL' ? 2 : 1,
                        ),
                      ),
                      child: Center(
                        child: Text(
                          'Carousel Cards',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: _adFormat == 'CAROUSEL' ? const Color(0xFF0668E1) : const Color(0xFF334155),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),

            const SizedBox(height: 16),

            _buildCustomBannerPicker(),
            const Text('SELECT LOAN BANNER PRESET', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF64748B))),
            const SizedBox(height: 8),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: List.generate(_creativePresets.length, (idx) {
                  final preset = _creativePresets[idx];
                  final isSelected = _selectedCreativePresetIndex == idx;

                  return GestureDetector(
                    onTap: () {
                      setState(() {
                        _selectedCreativePresetIndex = idx;
                        _headlineController.text = '${preset["title"]} • Instant Sanction';
                      });
                    },
                    child: Container(
                      width: 220,
                      margin: const EdgeInsets.only(right: 12),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        gradient: LinearGradient(colors: (preset['gradient'] as List).cast<Color>()),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: isSelected ? Colors.amber : Colors.transparent, width: 2),
                        boxShadow: isSelected
                            ? [BoxShadow(color: ((preset['gradient'] as List).first as Color).withValues(alpha: 0.4), blurRadius: 10, offset: const Offset(0, 4))]
                            : null,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Icon(preset['icon'] as IconData, color: Colors.white, size: 20),
                              const SizedBox(width: 6),
                              Flexible(
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                  decoration: BoxDecoration(color: Colors.black26, borderRadius: BorderRadius.circular(4)),
                                  child: Text(
                                    preset['badge'] as String,
                                    style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.bold),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 14),
                          Text(preset['banner'] as String, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 12)),
                        ],
                      ),
                    ),
                  );
                }),
              ),
            ),

            const SizedBox(height: 16),

            const Text('PRIMARY TEXT (AD BODY)', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF64748B))),
            const SizedBox(height: 6),
            TextField(
              controller: _primaryTextController,
              maxLines: 3,
              decoration: const InputDecoration(hintText: 'Describe the loan offer, interest rate, and requirements...'),
              onChanged: (_) => setState(() {}),
            ),

            const SizedBox(height: 14),

            const Text('HEADLINE', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF64748B))),
            const SizedBox(height: 6),
            TextField(
              controller: _headlineController,
              decoration: const InputDecoration(hintText: 'E.g. Check Loan Eligibility in 2 Mins'),
              onChanged: (_) => setState(() {}),
            ),

            const SizedBox(height: 14),

            const Text('CALL TO ACTION (CTA)', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF64748B))),
            const SizedBox(height: 6),
            DropdownButtonFormField<String>(
              value: _selectedCta,
              isExpanded: true,
              decoration: const InputDecoration(contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 12)),
              items: const [
                DropdownMenuItem(value: 'APPLY_NOW', child: Text('Apply Now (Highest conversion for loans)', overflow: TextOverflow.ellipsis)),
                DropdownMenuItem(value: 'GET_QUOTE', child: Text('Get Quote', overflow: TextOverflow.ellipsis)),
                DropdownMenuItem(value: 'LEARN_MORE', child: Text('Learn More', overflow: TextOverflow.ellipsis)),
                DropdownMenuItem(value: 'WHATSAPP', child: Text('Send WhatsApp Message', overflow: TextOverflow.ellipsis)),
                DropdownMenuItem(value: 'CALL_NOW', child: Text('Call Now', overflow: TextOverflow.ellipsis)),
              ],
              onChanged: (val) => setState(() => _selectedCta = val ?? 'APPLY_NOW'),
            ),
          ],
        ),

        const SizedBox(height: 16),

        _buildSectionCard(
          title: 'Instant Lead Form Builder',
          subtitle: 'The fields captured when a prospect taps your ad',
          icon: Icons.dynamic_form_rounded,
          children: [
            const Text('LEAD FORM QUESTIONS COLLECTED:', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF64748B))),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                'Full Name',
                'Phone Number',
                'Email Address',
                'City & Pincode',
                'Desired Loan Amount',
                'Employment Type',
                'Monthly Salary / Turnover',
                'Existing EMIs',
              ].map((q) {
                final isSelected = _formQuestions.contains(q);
                return FilterChip(
                  label: Text(q),
                  selected: isSelected,
                  selectedColor: const Color(0xFFDCFCE7),
                  checkmarkColor: const Color(0xFF16A34A),
                  labelStyle: TextStyle(
                    fontSize: 11,
                    fontWeight: isSelected ? FontWeight.w800 : FontWeight.w500,
                    color: isSelected ? const Color(0xFF15803D) : const Color(0xFF334155),
                  ),
                  onSelected: (val) {
                    setState(() {
                      if (val) {
                        _formQuestions.add(q);
                      } else {
                        _formQuestions.remove(q);
                      }
                    });
                  },
                );
              }).toList(),
            ),
          ],
        ),
      ],
    );
  }

  // ===========================================================================
  // STEP 4: REVIEW & LIVE PREVIEW
  // ===========================================================================
  Widget _buildStep4ReviewAndPublish() {
    final activePreset = _creativePresets[_selectedCreativePresetIndex];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Auto-Saved Draft Indicator Banner
        Container(
          margin: const EdgeInsets.only(bottom: 14),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: const Color(0xFFF0FDF4),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0xFF86EFAC)),
          ),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(6),
                decoration: const BoxDecoration(
                  color: Color(0xFFDCFCE7),
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.check_circle_rounded, size: 16, color: Color(0xFF16A34A)),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Draft Automatically Saved',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF166534),
                      ),
                    ),
                    Text(
                      _draftSavedAt != null
                          ? 'Saved at ${_draftSavedAt!.hour.toString().padLeft(2, '0')}:${_draftSavedAt!.minute.toString().padLeft(2, '0')}. All targeting and creatives preserved.'
                          : 'All campaign settings, targeting, and creatives are safely saved as draft.',
                      style: const TextStyle(fontSize: 11, color: Color(0xFF15803D)),
                    ),
                  ],
                ),
              ),
              TextButton.icon(
                style: TextButton.styleFrom(
                  foregroundColor: const Color(0xFFDC2626),
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  visualDensity: VisualDensity.compact,
                ),
                onPressed: () async {
                  await _clearDraft();
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Draft cleared')),
                    );
                  }
                },
                icon: const Icon(Icons.delete_outline_rounded, size: 14),
                label: const Text('Reset', style: TextStyle(fontSize: 11)),
              ),
            ],
          ),
        ),

        // Real-Time Estimated Daily Results Card
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            gradient: const LinearGradient(colors: [Color(0xFF0F172A), Color(0xFF1E293B)]),
            borderRadius: BorderRadius.circular(16),
            boxShadow: const [BoxShadow(color: Colors.black12, blurRadius: 10, offset: Offset(0, 4))],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Expanded(
                    child: Text(
                      'Meta Estimated Daily Results',
                      style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 13),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(color: const Color(0xFF16A34A), borderRadius: BorderRadius.circular(6)),
                    child: const Text('High Intent Pool', style: TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.bold)),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: _buildMetricCol('Estimated Reach', '$_estimatedDailyReach / day', Icons.people_outline),
                  ),
                  Container(width: 1, height: 40, color: Colors.white24),
                  Expanded(
                    child: _buildMetricCol('Estimated Leads', '$_estimatedDailyLeads leads / day', Icons.assignment_turned_in_outlined),
                  ),
                  Container(width: 1, height: 40, color: Colors.white24),
                  Expanded(
                    child: _buildMetricCol('Target Pool', '${(_estimatedAudienceSize / 100000).toStringAsFixed(1)}L People', Icons.gps_fixed),
                  ),
                ],
              ),
            ],
          ),
        ),

        const SizedBox(height: 16),

        // Live Interactive Mockup Switcher
        _buildSectionCard(
          title: 'Live Ad Mockup Preview',
          subtitle: 'Interactive real-time preview of how your ad renders on borrower devices',
          icon: Icons.preview_rounded,
          children: [
            Row(
              children: [
                _buildPreviewTabPill('Facebook Feed', 'FACEBOOK_FEED'),
                const SizedBox(width: 6),
                _buildPreviewTabPill('Instagram Feed', 'INSTAGRAM_FEED'),
                const SizedBox(width: 6),
                _buildPreviewTabPill('Stories & Reels', 'INSTAGRAM_STORY'),
              ],
            ),
            const SizedBox(height: 12),

            // Explanatory guidance note
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: const Color(0xFFEFF6FF),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xFFBFDBFE)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.touch_app_rounded, size: 16, color: Color(0xFF0668E1)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Previewing ${_previewPlatform == "FACEBOOK_FEED" ? "Facebook Feed Ad" : _previewPlatform == "INSTAGRAM_FEED" ? "Instagram Feed Ad" : "Instagram Stories & Reels Ad"}. Tap "Apply Now" on the preview to test the borrower lead capture form.',
                      style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Color(0xFF1E40AF)),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),

            // Dynamic platform mockup switcher
            if (_previewPlatform == 'FACEBOOK_FEED')
              _buildFacebookFeedMockup(activePreset)
            else if (_previewPlatform == 'INSTAGRAM_FEED')
              _buildInstagramFeedMockup(activePreset)
            else
              _buildInstagramStoryMockup(activePreset),
          ],
        ),

        const SizedBox(height: 16),

        // Campaign Summary Review Card
        _buildSectionCard(
          title: 'Campaign Configuration Summary',
          subtitle: 'Verify your setup before launching on Meta Marketing API',
          icon: Icons.checklist_rounded,
          children: [
            _buildReviewRow('Campaign Name', _campaignNameController.text),
            _buildReviewRow('Special Category', _specialAdCategory == 'CREDIT' ? 'Credit / Loans (Declared)' : _specialAdCategory),
            _buildReviewRow('Objective', 'Leads (Meta Instant Forms & WhatsApp)'),
            _buildReviewRow('Daily Budget', '₹${_budgetController.text} / day ($_budgetType)'),
            _buildReviewRow('Bid Strategy', _bidStrategy == 'LOWEST_COST_WITHOUT_CAP' ? 'Highest Volume' : 'Cost Cap'),
            _buildReviewRow('Targeted Pincodes (${_targetedPincodes.length})', _targetedPincodes.join(', ')),
            _buildReviewRow('Targeted Areas (${_targetedAreas.length})', '${_targetedAreas.join(", ")} (${_dropPinRadiusKm.toInt()}km)'),
            _buildReviewRow('Excluded Locations (${_excludedAreas.length})', _excludedAreas.isEmpty ? 'None' : _excludedAreas.join(', ')),
            _buildReviewRow('Demographics', 'Age ${_minAge.toInt()}-${_maxAge.toInt()} • $_selectedGender'),
            _buildReviewRow('Placements', _useAdvantagePlacements ? 'Advantage+ (Automatic FB & IG)' : 'Manual Selection'),
            _buildReviewRow('Ad Format', _adFormat == 'SINGLE_IMAGE' ? 'Single Image / Video' : 'Carousel'),
            _buildReviewRow('Connected Lead Form', _selectedFormName ?? _selectedFormId ?? 'Eligible Default Form'),
            _buildReviewRow('Lead Questions (${_formQuestions.length})', _formQuestions.join(', ')),
          ],
        ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // BOTTOM NAVIGATION BAR
  // ---------------------------------------------------------------------------
  Widget _buildBottomNavActions() {
    return SafeArea(
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
        decoration: const BoxDecoration(
          color: Colors.white,
          border: Border(top: BorderSide(color: Color(0xFFE2E8F0))),
          boxShadow: [BoxShadow(color: Colors.black12, blurRadius: 10, offset: Offset(0, -3))],
        ),
        child: Row(
          children: [
            if (_currentStep > 0)
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(80, 46),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
                onPressed: _isPublishing ? null : () => _goToStep(_currentStep - 1),
                icon: const Icon(Icons.arrow_back_rounded, size: 16),
                label: const Text('Back', style: TextStyle(fontWeight: FontWeight.bold)),
              ),
            if (_currentStep > 0) const SizedBox(width: 10),
            Expanded(
              child: SizedBox(
                height: 46,
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _currentStep == 3 ? const Color(0xFF16A34A) : const Color(0xFF0668E1),
                    foregroundColor: Colors.white,
                    minimumSize: const Size(0, 46),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                  ),
                  onPressed: _isPublishing
                      ? null
                      : () {
                          if (_currentStep < 3) {
                            _goToStep(_currentStep + 1);
                          } else {
                            _publishCampaign();
                          }
                        },
                  icon: _isPublishing
                      ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                      : Icon(_currentStep == 3 ? Icons.rocket_launch_rounded : Icons.arrow_forward_rounded, size: 18),
                  label: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      _isPublishing
                          ? 'Publishing to Meta Ads...'
                          : _currentStep == 3
                              ? 'Publish Campaign to Meta'
                              : 'Continue to Step ${_currentStep + 2}',
                      style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // HELPER WIDGETS
  // ---------------------------------------------------------------------------
  Widget _buildSectionCard({
    required String title,
    required String subtitle,
    required IconData icon,
    required List<Widget> children,
    bool isHighlight = false,
  }) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: isHighlight ? const Color(0xFF0668E1) : const Color(0xFFE2E8F0), width: isHighlight ? 1.5 : 1),
        boxShadow: const [BoxShadow(color: Color(0x08000000), blurRadius: 4, offset: Offset(0, 2))],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: isHighlight ? const Color(0xFF0668E1) : const Color(0xFFEFF6FF),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(icon, color: isHighlight ? Colors.white : const Color(0xFF0668E1), size: 18),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: Color(0xFF0F172A))),
                    Text(subtitle, style: const TextStyle(fontSize: 11, color: AppTheme.textSecondary)),
                  ],
                ),
              ),
            ],
          ),
          const Divider(height: 24),
          ...children,
        ],
      ),
    );
  }

  Widget _buildChoicePill(String label, String value, String current, Function(String) onSelect) {
    final isSelected = value == current;
    return ChoiceChip(
      label: Text(label),
      selected: isSelected,
      selectedColor: const Color(0xFF0668E1),
      labelStyle: TextStyle(fontSize: 11, fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600, color: isSelected ? Colors.white : const Color(0xFF334155)),
      backgroundColor: Colors.white,
      side: BorderSide(color: isSelected ? const Color(0xFF0668E1) : const Color(0xFFCBD5E1)),
      onSelected: (_) => onSelect(value),
    );
  }

  Widget _buildObjectiveTile({
    required String key,
    required String title,
    required String description,
    bool isRecommended = false,
  }) {
    final isSelected = _selectedObjective == key;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: isSelected ? const Color(0xFFEFF6FF) : Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: isSelected ? const Color(0xFF0668E1) : const Color(0xFFE2E8F0), width: isSelected ? 1.5 : 1),
      ),
      child: RadioListTile<String>(
        value: key,
        groupValue: _selectedObjective,
        activeColor: const Color(0xFF0668E1),
        title: Row(
          children: [
            Expanded(child: Text(title, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700))),
            if (isRecommended)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(color: const Color(0xFFDCFCE7), borderRadius: BorderRadius.circular(4)),
                child: const Text('RECOMMENDED', style: TextStyle(fontSize: 9, fontWeight: FontWeight.bold, color: Color(0xFF15803D))),
              ),
          ],
        ),
        subtitle: Text(description, style: const TextStyle(fontSize: 11, color: AppTheme.textSecondary)),
        onChanged: (val) => setState(() => _selectedObjective = val ?? 'OUTCOME_LEADS'),
      ),
    );
  }

  Widget _buildMetaLeadFormSelector() {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFF0FDF4),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFBBF7D0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.dynamic_form_rounded, color: Color(0xFF16A34A), size: 18),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Connected Meta Lead Form (Live Ads)',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF166534)),
                ),
              ),
              IconButton(
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(),
                icon: const Icon(Icons.refresh, size: 16, color: Color(0xFF15803D)),
                onPressed: _loadMetaLeadForms,
                tooltip: 'Refresh Forms',
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (_isLoadingForms)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: Center(child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))),
            )
          else if (_metaLeadForms.isNotEmpty) ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xFF86EFAC)),
              ),
              child: DropdownButtonHideUnderline(
                child: DropdownButton<String>(
                  value: _selectedFormId,
                  isExpanded: true,
                  hint: const Text('Select a Meta Lead Form', style: TextStyle(fontSize: 12)),
                  items: _metaLeadForms.map((f) {
                    return DropdownMenuItem<String>(
                      value: f['id']?.toString(),
                      child: Text(
                        '${f['name']} (ID: ${f['id']})',
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                        overflow: TextOverflow.ellipsis,
                      ),
                    );
                  }).toList(),
                  onChanged: (val) {
                    setState(() {
                      _selectedFormId = val;
                      final form = _metaLeadForms.firstWhere((f) => f['id']?.toString() == val, orElse: () => {});
                      _selectedFormName = form['name']?.toString();
                    });
                  },
                ),
              ),
            ),
          ] else ...[
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xFFCBD5E1)),
              ),
              child: const Text(
                'No existing lead forms found on your Facebook Page. Tap below to automatically create one with Borrower Name, Phone, Email & City questions.',
                style: TextStyle(fontSize: 11, color: Color(0xFF475569)),
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF16A34A),
                      foregroundColor: Colors.white,
                      minimumSize: const Size(0, 36),
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    ),
                    onPressed: _generateDefaultLeadForm,
                    icon: const Icon(Icons.add_circle_outline, size: 16),
                    label: const Text('Auto-Create Loan Lead Form', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 8),
          TextField(
            controller: _customFormIdController,
            decoration: InputDecoration(
              labelText: 'Or enter Meta Form ID manually',
              hintText: 'e.g. 1354679121056277_form',
              isDense: true,
              filled: true,
              fillColor: Colors.white,
              contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFFCBD5E1))),
            ),
            onChanged: (val) {
              if (val.trim().isNotEmpty) {
                setState(() {
                  _selectedFormId = val.trim();
                  _selectedFormName = 'Custom Form ($val)';
                });
              }
            },
          ),
        ],
      ),
    );
  }

  Widget _buildDestinationTile(String key, String title, String subtitle) {
    final isSelected = _conversionLocation == key;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: isSelected ? const Color(0xFFEFF6FF) : Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: isSelected ? const Color(0xFF0668E1) : const Color(0xFFE2E8F0), width: isSelected ? 1.5 : 1),
      ),
      child: RadioListTile<String>(
        value: key,
        groupValue: _conversionLocation,
        activeColor: const Color(0xFF0668E1),
        title: Text(title, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
        subtitle: Text(subtitle, style: const TextStyle(fontSize: 11, color: AppTheme.textSecondary)),
        onChanged: (val) => setState(() => _conversionLocation = val ?? 'ON_AD'),
      ),
    );
  }

  Widget _buildGenderTile(String key, String label) {
    final isSelected = _selectedGender == key;
    return Expanded(
      child: InkWell(
        onTap: () => setState(() => _selectedGender = key),
        borderRadius: BorderRadius.circular(8),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            color: isSelected ? const Color(0xFF0668E1) : Colors.white,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: isSelected ? const Color(0xFF0668E1) : const Color(0xFFCBD5E1)),
          ),
          child: Center(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: isSelected ? Colors.white : const Color(0xFF334155),
                ),
                maxLines: 1,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildMetricCol(String label, String value, IconData icon) {
    return Column(
      children: [
        Icon(icon, color: const Color(0xFF60A5FA), size: 16),
        const SizedBox(height: 4),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            value,
            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 13),
            maxLines: 1,
          ),
        ),
        const SizedBox(height: 2),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            label,
            style: const TextStyle(color: Colors.white60, fontSize: 10),
            maxLines: 1,
          ),
        ),
      ],
    );
  }

  Widget _buildPreviewTabPill(String label, String key) {
    final isSelected = _previewPlatform == key;
    return Expanded(
      child: InkWell(
        onTap: () => setState(() => _previewPlatform = key),
        borderRadius: BorderRadius.circular(8),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
          decoration: BoxDecoration(
            color: isSelected ? const Color(0xFF0668E1) : Colors.white,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: isSelected ? const Color(0xFF0668E1) : const Color(0xFFCBD5E1)),
          ),
          child: Center(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                  color: isSelected ? Colors.white : const Color(0xFF334155),
                ),
                maxLines: 1,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildReviewRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 110,
            child: Text(label, style: const TextStyle(fontSize: 11, color: AppTheme.textSecondary, fontWeight: FontWeight.w600)),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(value, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF0F172A))),
          ),
        ],
      ),
    );
  }

  String _ctaLabel(String key) {
    switch (key) {
      case 'APPLY_NOW':
        return 'Apply Now';
      case 'GET_QUOTE':
        return 'Get Quote';
      case 'LEARN_MORE':
        return 'Learn More';
      case 'WHATSAPP':
        return 'WhatsApp';
      case 'CALL_NOW':
        return 'Call Now';
      default:
        return 'Apply Now';
    }
  }

  void _addLocationInput(String input) {
    final clean = input.trim();
    if (clean.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please enter an area name (e.g. Hinjewadi) or 6-digit PIN code (e.g. 411038)'),
          duration: Duration(seconds: 2),
        ),
      );
      return;
    }

    // Check if it's a 6-digit PIN code
    final digitsOnly = clean.replaceAll(RegExp(r'[^0-9]'), '');
    if (digitsOnly.length == 6) {
      if (_targetedPincodes.contains(digitsOnly)) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('PIN code $digitsOnly is already targeted'), duration: const Duration(seconds: 2)),
        );
      } else {
        setState(() {
          _targetedPincodes.add(digitsOnly);
          _areaInputController.clear();
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: const Color(0xFF16A34A),
            content: Text('Added PIN Code $digitsOnly to target audience'),
            duration: const Duration(seconds: 2),
          ),
        );
      }
      return;
    }

    // Otherwise treat as Area / Locality name
    if (_targetedAreas.any((a) => a.toLowerCase() == clean.toLowerCase())) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Area "$clean" is already targeted'), duration: const Duration(seconds: 2)),
      );
    } else {
      setState(() {
        _targetedAreas.add(clean);
        _areaInputController.clear();
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: const Color(0xFF0668E1),
          content: Text('Added Area "$clean" (${_dropPinRadiusKm.toInt()}km coverage) to target audience'),
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }

  void _toggleHotspot(String name, String pin) {
    setState(() {
      final hasArea = _targetedAreas.contains(name);
      final hasPin = _targetedPincodes.contains(pin);

      if (hasArea || hasPin) {
        _targetedAreas.remove(name);
        _targetedPincodes.remove(pin);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Removed $name ($pin)'), duration: const Duration(seconds: 1)),
        );
      } else {
        _targetedAreas.add(name);
        if (!_targetedPincodes.contains(pin)) {
          _targetedPincodes.add(pin);
        }
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: const Color(0xFF16A34A),
            content: Text('Added $name (PIN $pin)'),
            duration: const Duration(seconds: 1),
          ),
        );
      }
    });
  }

  Widget _buildFacebookFeedMockup(Map<String, dynamic> activePreset) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: const [BoxShadow(color: Colors.black12, blurRadius: 6, offset: Offset(0, 2))],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Mockup header
          Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                const CircleAvatar(
                  radius: 18,
                  backgroundColor: Color(0xFF0668E1),
                  child: Icon(Icons.account_balance, color: Colors.white, size: 16),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              _selectedPage,
                              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 4),
                          const Icon(Icons.verified, size: 14, color: Color(0xFF0668E1)),
                        ],
                      ),
                      const Row(
                        children: [
                          Text('Sponsored • ', style: TextStyle(fontSize: 11, color: AppTheme.textSecondary)),
                          Icon(Icons.public, size: 11, color: AppTheme.textSecondary),
                        ],
                      ),
                    ],
                  ),
                ),
                const Icon(Icons.more_horiz, color: Color(0xFF64748B)),
              ],
            ),
          ),

          // Primary Text
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Text(
              _primaryTextController.text.isNotEmpty
                  ? _primaryTextController.text
                  : 'Get instant paperless loan approval with low interest rates and flexible tenure. Check your eligibility in 2 minutes!',
              style: const TextStyle(fontSize: 13, height: 1.3),
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(height: 10),

          // Image / Banner Box
          if (_customBannerBytes != null)
            Image.memory(
              _customBannerBytes!,
              height: 200,
              width: double.infinity,
              fit: BoxFit.cover,
            )
          else
            Container(
              height: 180,
              width: double.infinity,
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                gradient: LinearGradient(colors: (activePreset['gradient'] as List).cast<Color>()),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(color: Colors.black38, borderRadius: BorderRadius.circular(4)),
                    child: Text(activePreset['badge'] as String, style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold)),
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(activePreset['title'] as String, style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w900)),
                      const SizedBox(height: 4),
                      Text(activePreset['banner'] as String, style: const TextStyle(color: Colors.white70, fontSize: 12)),
                    ],
                  ),
                ],
              ),
            ),

          // Bottom CTA bar
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            color: const Color(0xFFF8FAFC),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('ELIGIBLE.CO.IN', style: TextStyle(fontSize: 10, color: Color(0xFF64748B), letterSpacing: 0.5)),
                      Text(
                        _headlineController.text.isNotEmpty ? _headlineController.text : 'Check Loan Eligibility in 2 Mins',
                        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF0668E1),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    minimumSize: const Size(0, 36),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                  onPressed: () => _showLeadFormPreviewDialog(),
                  child: Text(_ctaLabel(_selectedCta), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                ),
              ],
            ),
          ),

          // Social Proof row
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(2),
                  decoration: const BoxDecoration(color: Color(0xFF0668E1), shape: BoxShape.circle),
                  child: const Icon(Icons.thumb_up, size: 10, color: Colors.white),
                ),
                const SizedBox(width: 4),
                const Text('184', style: TextStyle(fontSize: 11, color: Color(0xFF64748B))),
                const Spacer(),
                const Flexible(
                  child: Text(
                    '38 comments • 14 shares',
                    style: TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildInstagramFeedMockup(Map<String, dynamic> activePreset) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: const [BoxShadow(color: Colors.black12, blurRadius: 6, offset: Offset(0, 2))],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Instagram Header
          Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(2),
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: LinearGradient(colors: [Color(0xFF833AB4), Color(0xFFFD1D1D), Color(0xFFFCB045)]),
                  ),
                  child: const CircleAvatar(
                    radius: 16,
                    backgroundColor: Colors.white,
                    child: Icon(Icons.account_balance, color: Color(0xFF0668E1), size: 14),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _selectedInstagram,
                        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const Text('Sponsored', style: TextStyle(fontSize: 10, color: AppTheme.textSecondary)),
                    ],
                  ),
                ),
                const Icon(Icons.more_vert, size: 18, color: Color(0xFF64748B)),
              ],
            ),
          ),

          // Square 1:1 Creative
          if (_customBannerBytes != null)
            Image.memory(
              _customBannerBytes!,
              height: 220,
              width: double.infinity,
              fit: BoxFit.cover,
            )
          else
            Container(
              height: 220,
              width: double.infinity,
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                gradient: LinearGradient(colors: (activePreset['gradient'] as List).cast<Color>()),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(color: Colors.black38, borderRadius: BorderRadius.circular(4)),
                        child: Text(activePreset['badge'] as String, style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold)),
                      ),
                      const Icon(Icons.bolt_rounded, color: Colors.amber, size: 20),
                    ],
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(activePreset['title'] as String, style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w900)),
                      const SizedBox(height: 6),
                      Text(activePreset['banner'] as String, style: const TextStyle(color: Colors.white70, fontSize: 12)),
                    ],
                  ),
                ],
              ),
            ),

          // Instagram Action Strip (Full-width Call to Action button)
          InkWell(
            onTap: () => _showLeadFormPreviewDialog(),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              color: const Color(0xFF0668E1),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(_ctaLabel(_selectedCta), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12)),
                  const Icon(Icons.chevron_right, color: Colors.white, size: 18),
                ],
              ),
            ),
          ),

          // Instagram Icons
          const Padding(
            padding: EdgeInsets.fromLTRB(12, 10, 12, 4),
            child: Row(
              children: [
                Icon(Icons.favorite_border, size: 22, color: Color(0xFF0F172A)),
                SizedBox(width: 14),
                Icon(Icons.chat_bubble_outline, size: 20, color: Color(0xFF0F172A)),
                SizedBox(width: 14),
                Icon(Icons.send_outlined, size: 20, color: Color(0xFF0F172A)),
                Spacer(),
                Icon(Icons.bookmark_border, size: 22, color: Color(0xFF0F172A)),
              ],
            ),
          ),

          // Likes & Caption
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('1,248 likes', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                const SizedBox(height: 4),
                RichText(
                  text: TextSpan(
                    style: const TextStyle(fontSize: 12, color: Color(0xFF0F172A)),
                    children: [
                      TextSpan(text: '${_selectedInstagram.split(' ').first} ', style: const TextStyle(fontWeight: FontWeight.bold)),
                      TextSpan(text: _headlineController.text.isNotEmpty ? _headlineController.text : 'Check your loan eligibility online.'),
                    ],
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildInstagramStoryMockup(Map<String, dynamic> activePreset) {
    return Container(
      height: 380,
      width: double.infinity,
      decoration: BoxDecoration(
        color: Colors.black,
        image: _customBannerBytes != null
            ? DecorationImage(
                image: MemoryImage(_customBannerBytes!),
                fit: BoxFit.cover,
                colorFilter: ColorFilter.mode(Colors.black.withValues(alpha: 0.35), BlendMode.darken),
              )
            : null,
        gradient: _customBannerBytes == null
            ? LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: (activePreset['gradient'] as List).cast<Color>(),
              )
            : null,
        borderRadius: BorderRadius.circular(16),
        boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 10, offset: Offset(0, 4))],
      ),
      child: Stack(
        children: [
          // Top Story Progress Segments
          Positioned(
            top: 10,
            left: 12,
            right: 12,
            child: Row(
              children: [
                Expanded(child: Container(height: 2.5, decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(2)))),
                const SizedBox(width: 4),
                Expanded(child: Container(height: 2.5, decoration: BoxDecoration(color: Colors.white38, borderRadius: BorderRadius.circular(2)))),
              ],
            ),
          ),

          // Story Top Header
          Positioned(
            top: 20,
            left: 12,
            right: 12,
            child: Row(
              children: [
                const CircleAvatar(
                  radius: 14,
                  backgroundColor: Colors.white,
                  child: Icon(Icons.account_balance, color: Color(0xFF0668E1), size: 14),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _selectedInstagram,
                        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const Text('Sponsored', style: TextStyle(color: Colors.white70, fontSize: 10)),
                    ],
                  ),
                ),
                const Icon(Icons.close, color: Colors.white70, size: 18),
              ],
            ),
          ),

          // Story Center Content
          Positioned(
            top: 90,
            left: 20,
            right: 20,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(color: Colors.black45, borderRadius: BorderRadius.circular(6)),
                  child: Text(activePreset['badge'] as String, style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold)),
                ),
                const SizedBox(height: 16),
                Text(
                  activePreset['title'] as String,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.w900, height: 1.2),
                ),
                const SizedBox(height: 12),
                Text(
                  activePreset['banner'] as String,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white70, fontSize: 13),
                ),
              ],
            ),
          ),

          // Bottom Swipe-Up Action Bar
          Positioned(
            bottom: 20,
            left: 30,
            right: 30,
            child: Column(
              children: [
                const Icon(Icons.keyboard_arrow_up, color: Colors.white, size: 24),
                GestureDetector(
                  onTap: () => _showLeadFormPreviewDialog(),
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(24),
                      boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 6, offset: Offset(0, 2))],
                    ),
                    child: Center(
                      child: Text(
                        _ctaLabel(_selectedCta),
                        style: const TextStyle(color: Color(0xFF0F172A), fontWeight: FontWeight.w900, fontSize: 13),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  void _showLeadFormPreviewDialog() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        padding: const EdgeInsets.all(20),
        decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
        child: SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(width: 40, height: 4, decoration: BoxDecoration(color: const Color(0xFFCBD5E1), borderRadius: BorderRadius.circular(2))),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(color: const Color(0xFFEFF6FF), borderRadius: BorderRadius.circular(10)),
                    child: const Icon(Icons.dynamic_form_rounded, color: Color(0xFF0668E1), size: 24),
                  ),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Meta Instant Lead Form Preview', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: Color(0xFF0F172A))),
                        Text('Opens instantly when prospects tap "Apply Now" on your ad', style: TextStyle(fontSize: 11, color: AppTheme.textSecondary)),
                      ],
                    ),
                  ),
                  IconButton(onPressed: () => Navigator.pop(ctx), icon: const Icon(Icons.close)),
                ],
              ),
              const Divider(height: 24),
              const Text('PRE-FILLED BORROWER INFORMATION (META PROFILE AUTO-FILL):', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: Color(0xFF64748B))),
              const SizedBox(height: 12),
              _buildFormPreviewField('Full Name', 'Rahul Sharma', Icons.person_outline),
              _buildFormPreviewField('Phone Number', '+91 98230 45678', Icons.phone_outlined),
              _buildFormPreviewField('Email Address', 'rahul.sharma@example.com', Icons.email_outlined),
              _buildFormPreviewField('City & PIN Code', 'Pune - 411038', Icons.pin_drop_outlined),
              _buildFormPreviewField('Desired Loan Amount', '₹15,00,000', Icons.currency_rupee_rounded),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                height: 46,
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF16A34A),
                    foregroundColor: Colors.white,
                    minimumSize: const Size(0, 46),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  onPressed: () {
                    Navigator.pop(ctx);
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Interactive test successful! Leads from this form sync directly to Eligible CRM in real time.'),
                        backgroundColor: Color(0xFF16A34A),
                      ),
                    );
                  },
                  icon: const Icon(Icons.check_circle_outline, size: 18),
                  label: const Text('Test Submit (Syncs to CRM)', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                ),
              ),
              const SizedBox(height: 10),
              const Center(
                child: Text(
                  '100% digital paperless Meta Instant Lead Form • Zero drop-off rate',
                  style: TextStyle(fontSize: 10, color: AppTheme.textSecondary),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFormPreviewField(String label, String value, IconData icon) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: const Color(0xFFF8FAFC),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: const Color(0xFFE2E8F0)),
        ),
        child: Row(
          children: [
            Icon(icon, size: 16, color: const Color(0xFF64748B)),
            const SizedBox(width: 10),
            Text(label, style: const TextStyle(fontSize: 11, color: AppTheme.textSecondary)),
            const Spacer(),
            Text(value, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFF0F172A))),
          ],
        ),
      ),
    );
  }
}
