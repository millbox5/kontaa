import 'package:flutter/widgets.dart';
import 'package:lucide_flutter/lucide_flutter.dart';

/// A ready-made category a school can add with one tap.
class DefaultCategory {
  const DefaultCategory(this.name, this.description, this.iconName);

  final String name;
  final String description;

  /// Stored on the category so the list can show the same icon later.
  final String iconName;
}

/// Categories most schools stock, offered as suggestions in the manager.
const defaultCategories = <DefaultCategory>[
  DefaultCategory(
    'Stationery',
    'Pens, exercise books, chalk, paper',
    'stationery',
  ),
  DefaultCategory(
    'Textbooks & Library',
    'Textbooks, readers, reference books',
    'books',
  ),
  DefaultCategory(
    'Teaching Aids',
    'Charts, maps, models, flash cards',
    'teaching',
  ),
  DefaultCategory('Science Lab', 'Chemicals, glassware, lab equipment', 'lab'),
  DefaultCategory('ICT & Electronics', 'Computers, projectors, cables', 'ict'),
  DefaultCategory(
    'Sports & Games',
    'Balls, nets, jerseys, equipment',
    'sports',
  ),
  DefaultCategory(
    'Food & Kitchen',
    'Rice, beans, maize, cooking items',
    'kitchen',
  ),
  DefaultCategory(
    'Cleaning & Hygiene',
    'Soap, detergents, brooms, mops',
    'cleaning',
  ),
  DefaultCategory(
    'First Aid & Health',
    'Medicines, bandages, sanitary pads',
    'health',
  ),
  DefaultCategory(
    'Boarding & Dormitory',
    'Mattresses, blankets, bed sheets',
    'boarding',
  ),
  DefaultCategory('Furniture', 'Desks, chairs, cupboards, boards', 'furniture'),
  DefaultCategory('Uniforms', 'School uniforms, sweaters, shoes', 'uniforms'),
  DefaultCategory(
    'Maintenance & Tools',
    'Tools, bulbs, paint, plumbing',
    'tools',
  ),
  DefaultCategory(
    'Office Supplies',
    'Files, toner, stamps, envelopes',
    'office',
  ),
];

/// Icon for a category, falling back to a generic one for custom categories.
IconData categoryIcon(String? iconName) => switch (iconName) {
  'stationery' => LucideIcons.pencilLine,
  'books' => LucideIcons.bookOpen,
  'teaching' => LucideIcons.presentation,
  'lab' => LucideIcons.flaskConical,
  'ict' => LucideIcons.monitor,
  'sports' => LucideIcons.trophy,
  'kitchen' => LucideIcons.utensils,
  'cleaning' => LucideIcons.sprayCan,
  'health' => LucideIcons.heartPulse,
  'boarding' => LucideIcons.bedDouble,
  'furniture' => LucideIcons.armchair,
  'uniforms' => LucideIcons.shirt,
  'tools' => LucideIcons.wrench,
  'office' => LucideIcons.briefcase,
  _ => LucideIcons.layers,
};
