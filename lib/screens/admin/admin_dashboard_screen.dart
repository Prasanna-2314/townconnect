import 'package:flutter/material.dart';
import '../../core/constants/app_colors.dart';

class AdminDashboardScreen extends StatefulWidget {
  const AdminDashboardScreen({super.key});

  @override
  State<AdminDashboardScreen> createState() => _AdminDashboardScreenState();
}

class _AdminDashboardScreenState extends State<AdminDashboardScreen> {
  final List<Map<String, String>> _pendingWorkers = [
    {'name': 'Worker 1', 'profession': 'Plumber', 'status': 'Awaiting verification'},
    {'name': 'Worker 2', 'profession': 'Electrician', 'status': 'Awaiting verification'},
    {'name': 'Worker 3', 'profession': 'Carpenter', 'status': 'Awaiting verification'},
  ];

  void _updateVerification(int index, String decision) {
    final name = _pendingWorkers[index]['name']!;
    setState(() {
      _pendingWorkers[index]['status'] = decision;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('$name marked as $decision.')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pendingCount = _pendingWorkers
        .where((w) => w['status'] == 'Awaiting verification')
        .length;

    return Scaffold(
      appBar: AppBar(title: const Text('Admin Dashboard')),
      body: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Platform Overview',
              style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: _buildStatCard(
                    'Pending Approvals',
                    '$pendingCount',
                    Colors.orange,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _buildStatCard(
                    'Active Jobs',
                    '45',
                    AppColors.primaryColor,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 24),
            const Text(
              'Pending Verifications',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 12),
            Expanded(
              child: ListView.builder(
                itemCount: _pendingWorkers.length,
                itemBuilder: (context, index) {
                  final worker = _pendingWorkers[index];
                  final status = worker['status']!;
                  final isPending = status == 'Awaiting verification';
                  return Card(
                    margin: const EdgeInsets.only(bottom: 12),
                    child: ListTile(
                      leading: const CircleAvatar(child: Icon(Icons.person)),
                      title: Text('${worker['name']} - ${worker['profession']}'),
                      subtitle: Text(status),
                      trailing: isPending
                          ? Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  tooltip: 'Approve',
                                  icon: const Icon(
                                    Icons.check_circle,
                                    color: Colors.green,
                                  ),
                                  onPressed: () =>
                                      _updateVerification(index, 'Verified'),
                                ),
                                IconButton(
                                  tooltip: 'Reject',
                                  icon: const Icon(
                                    Icons.cancel,
                                    color: Colors.red,
                                  ),
                                  onPressed: () =>
                                      _updateVerification(index, 'Rejected'),
                                ),
                              ],
                            )
                          : Chip(
                              label: Text(
                                status,
                                style: const TextStyle(fontSize: 12),
                              ),
                            ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStatCard(String title, String val, Color color) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            val,
            style: TextStyle(
              fontSize: 28,
              fontWeight: FontWeight.bold,
              color: color,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            title,
            style: TextStyle(color: color, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }
}
