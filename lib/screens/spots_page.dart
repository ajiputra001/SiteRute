import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';

import '../core/geo.dart';
import '../models/spot.dart';
import '../services/spot_store.dart';

IconData _categoryIcon(SpotCategory category) => switch (category) {
      SpotCategory.pickup => Icons.inventory_2_outlined,
      SpotCategory.returnArea => Icons.replay_outlined,
      SpotCategory.delivery => Icons.local_shipping_outlined,
    };

Color _categoryColor(SpotCategory category) => switch (category) {
      SpotCategory.pickup => const Color(0xFF2E9E6B),
      SpotCategory.returnArea => const Color(0xFF2F7FD6),
      SpotCategory.delivery => const Color(0xFFD9822B),
    };

/// Name + category returned by [SpotDialog].
class SpotDraft {
  const SpotDraft(this.name, this.category);

  final String name;
  final SpotCategory category;
}

/// Name + category prompt that owns its controller for the lifetime of the route.
///
/// Disposing a controller right after `Navigator.pop` throws
/// `'_dependents.isEmpty': is not true` because the field is still mounted while
/// the dialog animates out — hence the dedicated stateful widget.
class SpotDialog extends StatefulWidget {
  const SpotDialog({
    super.key,
    required this.title,
    required this.initialName,
    required this.initialCategory,
    required this.actionLabel,
  });

  final String title;
  final String initialName;
  final SpotCategory initialCategory;
  final String actionLabel;

  @override
  State<SpotDialog> createState() => _SpotDialogState();
}

class _SpotDialogState extends State<SpotDialog> {
  late final TextEditingController _controller =
      TextEditingController(text: widget.initialName);
  late SpotCategory _category = widget.initialCategory;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    Navigator.pop(context, SpotDraft(_controller.text, _category));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: Text(widget.title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _controller,
            autofocus: true,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(labelText: 'Nama'),
            onSubmitted: (_) => _submit(),
          ),
          const SizedBox(height: 16),
          Text(
            'Kategori',
            style: theme.textTheme.labelMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final category in SpotCategory.values)
                ChoiceChip(
                  label: Text(category.label),
                  avatar: Icon(
                    _categoryIcon(category),
                    size: 16,
                    color: _categoryColor(category),
                  ),
                  selected: _category == category,
                  onSelected: (_) => setState(() => _category = category),
                ),
            ],
          ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Batal')),
        FilledButton(
          onPressed: _submit,
          child: Text(widget.actionLabel),
        ),
      ],
    );
  }
}

/// Menu shown from the bookmark button: one card per saved-point group.
///
/// Pops the chosen [SpotCategory] so the caller can open its dedicated page.
class SpotsMenuSheet extends StatelessWidget {
  const SpotsMenuSheet({
    super.key,
    required this.spots,
    required this.onOpen,
  });

  final List<Spot> spots;
  final void Function(SpotCategory) onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
              child: Row(
                children: [
                  Icon(Icons.bookmarks_outlined,
                      size: 20, color: theme.colorScheme.primary),
                  const SizedBox(width: 10),
                  Text(
                    'Lokasi tersimpan',
                    style: theme.textTheme.titleSmall
                        ?.copyWith(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.primary.withOpacity(0.15),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      '${spots.length}',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.primary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            for (final category in SpotCategory.values) ...[
              _CategoryCard(
                category: category,
                count: spots.where((s) => s.category == category).length,
                onTap: () => onOpen(category),
              ),
              if (category != SpotCategory.values.last) const SizedBox(height: 10),
            ],
          ],
        ),
      ),
    );
  }
}

class _CategoryCard extends StatelessWidget {
  const _CategoryCard({
    required this.category,
    required this.count,
    required this.onTap,
  });

  final SpotCategory category;
  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = _categoryColor(category);

    return Material(
      color: color.withOpacity(0.08),
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: color.withOpacity(0.30)),
          ),
          child: Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: color.withOpacity(0.16),
                  shape: BoxShape.circle,
                ),
                child: Icon(_categoryIcon(category), size: 20, color: color),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      category.label,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      count == 0
                          ? 'Belum ada titik'
                          : '$count titik tersimpan',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(
                Icons.chevron_right,
                size: 22,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Dedicated page for one saved-point group (Pickup / Return / Delivery).
///
/// Owns the working copy of the full spot list and reports every change back
/// through [onSpotsChanged] so the map screen stays in sync even when the user
/// leaves via the system back gesture.
class SpotsCategoryPage extends StatefulWidget {
  const SpotsCategoryPage({
    super.key,
    required this.category,
    required this.spots,
    required this.target,
    required this.onSpotsChanged,
    required this.onPick,
  });

  final SpotCategory category;
  final List<Spot> spots;
  final LatLng target;
  final void Function(List<Spot>) onSpotsChanged;
  final void Function(Spot) onPick;

  @override
  State<SpotsCategoryPage> createState() => _SpotsCategoryPageState();
}

class _SpotsCategoryPageState extends State<SpotsCategoryPage> {
  late List<Spot> _spots = List<Spot>.of(widget.spots);

  List<Spot> get _items => _spots
      .where((spot) => spot.category == widget.category)
      .toList(growable: false);

  void _update(List<Spot> next) {
    setState(() => _spots = next);
    widget.onSpotsChanged(next);
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
      ));
  }

  Future<void> _saveCurrent() async {
    final draft = await showDialog<SpotDraft>(
      context: context,
      builder: (_) => SpotDialog(
        title: 'Simpan titik',
        initialName: 'Titik ${_spots.length + 1}',
        initialCategory: widget.category,
        actionLabel: 'Simpan',
      ),
    );
    if (draft == null || draft.name.trim().isEmpty || !mounted) return;

    final spot = Spot.at(
      widget.target,
      draft.name.trim(),
      category: draft.category,
    );
    _update([spot, ..._spots]);
    try {
      await SpotStore.save(_spots);
      _toast('Titik "${spot.name}" disimpan ke ${spot.category.label}.');
    } catch (e) {
      _toast('Gagal menyimpan titik: $e');
    }
  }

  Future<void> _editSpot(Spot spot) async {
    final draft = await showDialog<SpotDraft>(
      context: context,
      builder: (_) => SpotDialog(
        title: 'Ubah titik',
        initialName: spot.name,
        initialCategory: spot.category,
        actionLabel: 'Simpan',
      ),
    );
    if (draft == null || draft.name.trim().isEmpty || !mounted) return;

    final updated = spot.copyWith(
      name: draft.name.trim(),
      category: draft.category,
    );
    _update(_spots.map((s) => s.id == spot.id ? updated : s).toList());
    try {
      await SpotStore.save(_spots);
      if (updated.category != widget.category) {
        _toast('Titik dipindah ke ${updated.category.label}.');
      }
    } catch (e) {
      _toast('Gagal menyimpan: $e');
    }
  }

  Future<void> _deleteSpot(Spot spot) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Hapus "${spot.name}"?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Hapus'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    _update(_spots.where((s) => s.id != spot.id).toList(growable: true));
    try {
      await SpotStore.save(_spots);
    } catch (e) {
      _toast('Gagal menghapus titik: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = _categoryColor(widget.category);
    final items = _items;

    return Scaffold(
      appBar: AppBar(
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(_categoryIcon(widget.category), size: 20, color: color),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                widget.category.label,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
              decoration: BoxDecoration(
                color: color.withOpacity(0.15),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                '${items.length}',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: color,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _saveCurrent,
        backgroundColor: color,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.add_location_alt_outlined, size: 20),
        label: const Text('Simpan titik ini'),
      ),
      body: items.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(28, 0, 28, 80),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      _categoryIcon(widget.category),
                      size: 44,
                      color: color.withOpacity(0.55),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Belum ada titik di ${widget.category.label}',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Pilih lokasi di peta, lalu tekan "Simpan titik ini".',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            )
          : ListView.separated(
              padding: const EdgeInsets.only(top: 4, bottom: 96),
              itemCount: items.length,
              separatorBuilder: (_, __) => Divider(
                height: 1,
                indent: 20,
                endIndent: 20,
                color: theme.colorScheme.outlineVariant.withOpacity(0.4),
              ),
              itemBuilder: (context, index) {
                final spot = items[index];
                final active = (widget.target.latitude - spot.lat).abs() < 1e-9 &&
                    (widget.target.longitude - spot.lng).abs() < 1e-9;
                return ListTile(
                  contentPadding: const EdgeInsets.only(left: 20, right: 6),
                  leading: Icon(
                    active ? Icons.radio_button_checked : Icons.place_outlined,
                    size: 20,
                    color: active ? color : theme.colorScheme.onSurfaceVariant,
                  ),
                  title: Text(
                    spot.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: active ? FontWeight.w600 : FontWeight.w400,
                    ),
                  ),
                  subtitle: Text(
                    '${fmtCoord(spot.lat)}, ${fmtCoord(spot.lng)}',
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontFamily: 'monospace',
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: 'Ubah',
                        iconSize: 18,
                        visualDensity: VisualDensity.compact,
                        onPressed: () => _editSpot(spot),
                        icon: const Icon(Icons.edit_outlined),
                      ),
                      IconButton(
                        tooltip: 'Hapus',
                        iconSize: 18,
                        visualDensity: VisualDensity.compact,
                        color: theme.colorScheme.error,
                        onPressed: () => _deleteSpot(spot),
                        icon: const Icon(Icons.delete_outline),
                      ),
                    ],
                  ),
                  onTap: () {
                    widget.onPick(spot);
                    Navigator.pop(context);
                  },
                );
              },
            ),
    );
  }
}
