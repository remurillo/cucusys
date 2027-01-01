import 'package:flutter/material.dart';

import '../../data/help_articles.dart';
import '../../state/cucusys_controller.dart';
import '../widgets/noc_chrome.dart';

class HelpCenterDialog extends StatefulWidget {
  const HelpCenterDialog({
    super.key,
    required this.controller,
    this.initialArticleId,
  });

  final CucuSysController controller;
  final String? initialArticleId;

  @override
  State<HelpCenterDialog> createState() => _HelpCenterDialogState();
}

class _HelpCenterDialogState extends State<HelpCenterDialog> {
  final _searchCtrl = TextEditingController();
  late final List<HelpArticle> _allArticles;
  late String _selectedId;
  String _selectedCategory = 'Todas';

  @override
  void initState() {
    super.initState();
    _allArticles = HelpCatalog.buildArticles(widget.controller.moduleRegistry);
    _selectedId = widget.initialArticleId ?? _allArticles.first.id;
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final categories = <String>{
      'Todas',
      for (final a in _allArticles) a.category,
    }.toList();

    final query = _searchCtrl.text;
    final filtered = _allArticles.where((a) {
      if (_selectedCategory != 'Todas' && a.category != _selectedCategory) {
        return false;
      }
      return a.matchesQuery(query);
    }).toList();

    HelpArticle? selected;
    if (filtered.isNotEmpty) {
      selected = filtered.firstWhere(
        (a) => a.id == _selectedId,
        orElse: () => filtered.first,
      );
    }

    return AlertDialog(
      title: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(7),
            decoration: BoxDecoration(
              color: NocPalette.cyan.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(9),
            ),
            child: const Icon(
              Icons.help_outline,
              size: 20,
              color: NocPalette.cyan,
            ),
          ),
          const SizedBox(width: 10),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Centro de Ayuda de CucuSys',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 17),
                ),
                Text(
                  'Guía interactiva, búsqueda rápida y documentación automática de módulos (atajo F1)',
                  style: TextStyle(fontSize: 11.5, color: Colors.white60),
                ),
              ],
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 880,
        height: 540,
        child: Column(
          children: [
            // Buscador + chips de categorías
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _searchCtrl,
                    autofocus: true,
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      prefixIcon: const Icon(Icons.search, size: 18),
                      hintText:
                          'Buscar en la ayuda (ej. añadir servidor, fail2ban, reconocer, sftp, bandeja, relay…)',
                      isDense: true,
                      border: const OutlineInputBorder(),
                      suffixIcon: _searchCtrl.text.isEmpty
                          ? null
                          : IconButton(
                              icon: const Icon(Icons.clear, size: 17),
                              onPressed: () {
                                _searchCtrl.clear();
                                setState(() {});
                              },
                            ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: categories.map((cat) {
                    final isSel = _selectedCategory == cat;
                    return Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ChoiceChip(
                        visualDensity: VisualDensity.compact,
                        label: Text(cat, style: const TextStyle(fontSize: 11.5)),
                        selected: isSel,
                        onSelected: (_) =>
                            setState(() => _selectedCategory = cat),
                      ),
                    );
                  }).toList(),
                ),
              ),
            ),
            const SizedBox(height: 10),
            // Cuerpo maestro-detalle
            Expanded(
              child: filtered.isEmpty
                  ? const Center(
                      child: Text(
                        'No se encontraron temas de ayuda que coincidan con tu búsqueda.',
                      ),
                    )
                  : Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // Índice izquierdo
                        SizedBox(
                          width: 280,
                          child: Material(
                            color: Colors.white.withValues(alpha: 0.03),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                              side: BorderSide(
                                color: Colors.white.withValues(alpha: 0.08),
                              ),
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: ListView.separated(
                              padding: const EdgeInsets.all(6),
                              itemCount: filtered.length,
                              separatorBuilder: (_, _) =>
                                  const SizedBox(height: 2),
                              itemBuilder: (context, index) {
                                final article = filtered[index];
                                final isCurrent = selected?.id == article.id;
                                return ListTile(
                                  dense: true,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  selected: isCurrent,
                                  selectedTileColor:
                                      NocPalette.blue.withValues(alpha: 0.22),
                                  leading: Icon(
                                    article.icon,
                                    size: 18,
                                    color: article.accentColor,
                                  ),
                                  title: Text(
                                    article.title,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: isCurrent
                                          ? FontWeight.bold
                                          : FontWeight.w500,
                                    ),
                                  ),
                                  subtitle: Text(
                                    article.category,
                                    style: const TextStyle(fontSize: 10.5),
                                  ),
                                  onTap: () =>
                                      setState(() => _selectedId = article.id),
                                );
                              },
                            ),
                          ),
                        ),
                        const SizedBox(width: 14),
                        // Panel de lectura derecho
                        Expanded(
                          child: selected == null
                              ? const SizedBox.shrink()
                              : Container(
                                  padding: const EdgeInsets.all(18),
                                  decoration: BoxDecoration(
                                    color: Colors.white.withValues(alpha: 0.03),
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(
                                      color:
                                          Colors.white.withValues(alpha: 0.08),
                                    ),
                                  ),
                                  child: SingleChildScrollView(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Container(
                                              padding: const EdgeInsets.all(9),
                                              decoration: BoxDecoration(
                                                color: selected.accentColor
                                                    .withValues(alpha: 0.16),
                                                borderRadius:
                                                    BorderRadius.circular(10),
                                              ),
                                              child: Icon(
                                                selected.icon,
                                                color: selected.accentColor,
                                                size: 22,
                                              ),
                                            ),
                                            const SizedBox(width: 12),
                                            Expanded(
                                              child: Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  Text(
                                                    selected.title,
                                                    style: Theme.of(context)
                                                        .textTheme
                                                        .titleMedium
                                                        ?.copyWith(
                                                          fontWeight:
                                                              FontWeight.bold,
                                                        ),
                                                  ),
                                                  const SizedBox(height: 2),
                                                  Text(
                                                    selected.summary,
                                                    style: Theme.of(context)
                                                        .textTheme
                                                        .bodySmall,
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ],
                                        ),
                                        const Divider(height: 24),
                                        for (final section
                                            in selected.sections) ...[
                                          Text(
                                            section.heading,
                                            style: const TextStyle(
                                              fontWeight: FontWeight.bold,
                                              fontSize: 13.5,
                                              color: NocPalette.cyan,
                                            ),
                                          ),
                                          const SizedBox(height: 6),
                                          SelectableText(
                                            section.body,
                                            style: const TextStyle(
                                              fontSize: 13,
                                              height: 1.5,
                                            ),
                                          ),
                                          const SizedBox(height: 16),
                                        ],
                                      ],
                                    ),
                                  ),
                                ),
                        ),
                      ],
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cerrar'),
        ),
      ],
    );
  }
}
