import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:fl_chart/fl_chart.dart' as fl;

import '../../core/theme/app_colors.dart';
import 'app_mobile_shell.dart';

class PageHeader extends StatelessWidget {
  const PageHeader({
    required this.title,
    required this.subtitle,
    this.trailing,
    super.key,
  });

  final String title;
  final String subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final compact = constraints.maxWidth < 560;
      final heading = AppSectionTitle(title: title, subtitle: subtitle);
      if (trailing == null) return heading;
      if (compact) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            heading,
            const SizedBox(height: 12),
            Align(alignment: Alignment.centerRight, child: trailing),
          ],
        );
      }
      return Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(child: heading),
          const SizedBox(width: 16),
          trailing!,
        ],
      );
    },
  );
}

class KpiCard extends StatelessWidget {
  const KpiCard({
    required this.width,
    required this.label,
    required this.value,
    required this.icon,
    required this.tint,
    required this.iconColor,
    super.key,
  });

  final double width;
  final String label;
  final String value;
  final IconData icon;
  final Color tint;
  final Color iconColor;

  @override
  Widget build(BuildContext context) {
    final compact = width < 180;
    return SizedBox(
      width: width,
      child: Container(
        padding: EdgeInsets.all(compact ? 12 : 16),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [tint, Colors.white],
          ),
          borderRadius: BorderRadius.circular(16),
          boxShadow: const [
            BoxShadow(
              color: Color(0x143C3278),
              blurRadius: 20,
              offset: Offset(0, 6),
            ),
          ],
        ),
        child: Stack(
          children: [
            Positioned(
              right: -4,
              bottom: -7,
              child: Icon(
                icon,
                size: 54,
                color: iconColor.withValues(alpha: 0.12),
              ),
            ),
            Row(
              children: [
                Container(
                  width: compact ? 34 : 40,
                  height: compact ? 34 : 40,
                  decoration: BoxDecoration(
                    color: iconColor.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(icon, color: iconColor, size: compact ? 19 : 22),
                ),
                SizedBox(width: compact ? 8 : 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: AppColors.secondaryText,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        value,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleLarge?.copyWith(
                          color: AppColors.text,
                          fontSize: compact ? 16 : null,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class DashboardPanel extends StatelessWidget {
  const DashboardPanel({
    required this.title,
    required this.child,
    this.subtitle,
    super.key,
  });

  final String title;
  final String? subtitle;
  final Widget child;

  @override
  Widget build(BuildContext context) => AppCard(
    padding: const EdgeInsets.all(18),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          title,
          style: Theme.of(context).textTheme.titleMedium
              ?.copyWith(color: AppColors.text, fontWeight: FontWeight.w700),
        ),
        if (subtitle != null) ...[
          const SizedBox(height: 4),
          Text(
            subtitle!,
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: AppColors.secondaryText),
          ),
        ],
        const SizedBox(height: 16),
        child,
      ],
    ),
  );
}

class ProgressBar extends StatelessWidget {
  const ProgressBar({
    required this.label,
    required this.amount,
    required this.fraction,
    required this.percent,
    required this.color,
    super.key,
  });

  final String label;
  final String amount;
  final double fraction;
  final int percent;
  final Color color;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: Theme.of(context).textTheme.bodyMedium
                  ?.copyWith(color: AppColors.secondaryText),
            ),
          ),
          Text(
            amount,
            style: Theme.of(context).textTheme.bodyMedium
                ?.copyWith(color: AppColors.text, fontWeight: FontWeight.w700),
          ),
          const SizedBox(width: 12),
          SizedBox(
            width: 38,
            child: Text(
              '$percent%',
              textAlign: TextAlign.end,
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: AppColors.secondaryText),
            ),
          ),
        ],
      ),
      const SizedBox(height: 7),
      ClipRRect(
        borderRadius: BorderRadius.circular(99),
        child: LinearProgressIndicator(
          value: fraction.clamp(0.0, 1.0),
          minHeight: 8,
          backgroundColor: AppColors.border,
          color: color,
        ),
      ),
    ],
  );
}

class DonutChart extends StatelessWidget {
  const DonutChart({
    required this.occupied,
    required this.vacant,
    required this.total,
    this.size = 144,
    super.key,
  });

  final int occupied;
  final int vacant;
  final int total;
  final double size;

  @override
  Widget build(BuildContext context) {
    final percent = total == 0 ? 0 : (occupied * 100 / total).round();
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          fl.PieChart(
            fl.PieChartData(
              sectionsSpace: 2,
              centerSpaceRadius: size * 0.33,
              startDegreeOffset: -90,
              pieTouchData: fl.PieTouchData(enabled: false),
              sections: [
                if (total == 0)
                  fl.PieChartSectionData(
                    value: 1,
                    color: AppColors.border,
                    radius: size * 0.11,
                    showTitle: false,
                  ),
                if (occupied > 0)
                  fl.PieChartSectionData(
                    value: occupied.toDouble(),
                    color: AppColors.error,
                    radius: size * 0.11,
                    showTitle: false,
                  ),
                if (vacant > 0)
                  fl.PieChartSectionData(
                    value: vacant.toDouble(),
                    color: AppColors.chartPurpleStart,
                    radius: size * 0.11,
                    showTitle: false,
                  ),
              ],
            ),
          ),
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '$percent%',
                style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                  color: AppColors.text,
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text(
                'Occupied',
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: AppColors.secondaryText),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class LavenderDataTable extends StatelessWidget {
  const LavenderDataTable({
    required this.headers,
    required this.rows,
    super.key,
  });

  final List<String> headers;
  final List<List<String>> rows;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    child: DataTable(
      headingRowColor: const WidgetStatePropertyAll(AppColors.tableHeader),
      headingTextStyle: Theme.of(context).textTheme.labelMedium
          ?.copyWith(color: AppColors.text, fontWeight: FontWeight.w700),
      dataTextStyle: Theme.of(context).textTheme.bodySmall
          ?.copyWith(color: AppColors.text),
      columns: [for (final header in headers) DataColumn(label: Text(header))],
      rows: [
        for (final row in rows)
          DataRow(cells: [for (final value in row) DataCell(Text(value))]),
      ],
    ),
  );
}

class DashboardBarEntry {
  const DashboardBarEntry({required this.label, required this.value});

  final String label;
  final double value;
}

class BarChart extends StatelessWidget {
  const BarChart({required this.entries, super.key});

  final List<DashboardBarEntry> entries;

  @override
  Widget build(BuildContext context) {
    final values = entries.map((entry) => entry.value).toList();
    final high = values.isEmpty
        ? 1.0
        : values.fold<double>(0, (current, value) => math.max(current, value));
    final low = values.isEmpty
        ? 0.0
        : values.fold<double>(0, (current, value) => math.min(current, value));
    final maxY = high <= 0 ? 1.0 : high * 1.15;
    final minY = low >= 0 ? 0.0 : low * 1.15;
    final interval = math.max((maxY - minY) / 4, 1.0);
    final axisText = Theme.of(context).textTheme.labelSmall
        ?.copyWith(color: AppColors.secondaryText, fontSize: 9);

    return SizedBox(
      height: 188,
      child: fl.BarChart(
        fl.BarChartData(
          minY: minY,
          maxY: maxY,
          alignment: fl.BarChartAlignment.spaceAround,
          gridData: fl.FlGridData(
            show: true,
            drawVerticalLine: false,
            horizontalInterval: interval,
            getDrawingHorizontalLine: (_) =>
                const fl.FlLine(color: AppColors.border, strokeWidth: 1),
          ),
          borderData: fl.FlBorderData(show: false),
          barTouchData: fl.BarTouchData(enabled: false),
          titlesData: fl.FlTitlesData(
            topTitles: const fl.AxisTitles(
              sideTitles: fl.SideTitles(showTitles: false),
            ),
            rightTitles: const fl.AxisTitles(
              sideTitles: fl.SideTitles(showTitles: false),
            ),
            leftTitles: fl.AxisTitles(
              sideTitles: fl.SideTitles(
                showTitles: true,
                reservedSize: 38,
                interval: interval,
                getTitlesWidget: (value, _) => Text(
                  _compactValue(value),
                  style: axisText,
                  textAlign: TextAlign.end,
                ),
              ),
            ),
            bottomTitles: fl.AxisTitles(
              sideTitles: fl.SideTitles(
                showTitles: true,
                reservedSize: 24,
                getTitlesWidget: (value, _) {
                  final index = value.toInt();
                  if (index < 0 || index >= entries.length) {
                    return const SizedBox.shrink();
                  }
                  return Padding(
                    padding: const EdgeInsets.only(top: 5),
                    child: Text(entries[index].label, style: axisText),
                  );
                },
              ),
            ),
          ),
          barGroups: [
            for (var index = 0; index < entries.length; index++)
              fl.BarChartGroupData(
                x: index,
                barRods: [
                  fl.BarChartRodData(
                    toY: entries[index].value,
                    width: 18,
                    borderRadius: const BorderRadius.vertical(
                      top: Radius.circular(4),
                    ),
                    gradient: const LinearGradient(
                      begin: Alignment.bottomCenter,
                      end: Alignment.topCenter,
                      colors: [
                        AppColors.chartPurpleStart,
                        AppColors.chartPurpleEnd,
                      ],
                    ),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  String _compactValue(double value) {
    final absolute = value.abs();
    final suffix = absolute >= 10000000
        ? 'Cr'
        : absolute >= 100000
        ? 'L'
        : absolute >= 1000
        ? 'K'
        : '';
    final amount = absolute >= 10000000
        ? absolute / 10000000
        : absolute >= 100000
        ? absolute / 100000
        : absolute >= 1000
        ? absolute / 1000
        : absolute;
    final prefix = value < 0 ? '-' : '';
    return '$prefix${amount.toStringAsFixed(amount < 10 && suffix.isNotEmpty ? 1 : 0)}$suffix';
  }
}
