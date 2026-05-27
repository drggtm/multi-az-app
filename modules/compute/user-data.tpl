#!/bin/bash
yum update -y
yum install -y python3 awscli

# Create directories for app and its log file (writable by ec2-user)
mkdir -p /opt/time-api /var/log/time-api
touch /var/log/time-api/app.log
chown -R ec2-user:ec2-user /var/log/time-api

# Get instance metadata
INSTANCE_ID=$(curl -s http://169.254.169.254/latest/meta-data/instance-id)
AZ=$(curl -s http://169.254.169.254/latest/meta-data/placement/availability-zone)

# Create the Python server file
cat > /opt/time-api/server.py << 'EOF'
#!/usr/bin/env python3

from http.server import HTTPServer, BaseHTTPRequestHandler
import json
from datetime import datetime
import os
import socket

class TimeHandler(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path == '/time' or self.path == '/':
            self.send_response(200)
            self.send_header('Content-type', 'application/json')
            self.send_header('Access-Control-Allow-Origin', '*')
            self.end_headers()
            
            # Get current time
            current_time = datetime.now().isoformat()
            instance_id = os.environ.get('EC2_INSTANCE_ID', 'unknown')
            availability_zone = os.environ.get('EC2_AZ', 'unknown')
            hostname = socket.gethostname()
            
            response = {
                'current_time': current_time,
                'timezone': 'UTC',
                'instance_id': instance_id,
                'availability_zone': availability_zone,
                'hostname': hostname,
                'status': 'healthy',
                'version': '${app_version}'
            }
            
            self.wfile.write(json.dumps(response, indent=2).encode())
            
        elif self.path == '/health':
            # Health check endpoint for ALB
            self.send_response(200)
            self.send_header('Content-type', 'application/json')
            self.end_headers()
            
            health_response = {
                'status': 'healthy',
                'timestamp': datetime.now().isoformat(),
                'instance_id': os.environ.get('EC2_INSTANCE_ID', 'unknown')
            }
            
            self.wfile.write(json.dumps(health_response).encode())
            
        elif self.path == '/metrics':
            # Basic metrics endpoint
            self.send_response(200)
            self.send_header('Content-type', 'application/json')
            self.end_headers()
            
            import psutil
            
            metrics_response = {
                'cpu_percent': psutil.cpu_percent(),
                'memory_percent': psutil.virtual_memory().percent,
                'disk_percent': psutil.disk_usage('/').percent,
                'timestamp': datetime.now().isoformat()
            }
            
            self.wfile.write(json.dumps(metrics_response).encode())
            
        else:
            self.send_response(404)
            self.send_header('Content-type', 'application/json')
            self.end_headers()
            
            error_response = {
                'error': 'Not Found',
                'message': 'The requested endpoint was not found',
                'available_endpoints': ['/time', '/health', '/metrics']
            }
            
            self.wfile.write(json.dumps(error_response).encode())

def run_server(port=8080):
    server_address = ('', port)
    httpd = HTTPServer(server_address, TimeHandler)
    print(f"Time API server running on port {port}")
    print("Endpoints:")
    print("  GET /time - Returns current time")
    print("  GET /health - Health check")
    print("  GET /metrics - Basic system metrics")
    httpd.serve_forever()

if __name__ == '__main__':
    port = int(os.environ.get('PORT', 8080))
    run_server(port)
EOF

# Make it executable
chmod +x /opt/time-api/server.py

# Install psutil for metrics
pip3 install psutil

# Create systemd service for auto-start
cat > /etc/systemd/system/time-api.service << EOF
[Unit]
Description=Time API Service
After=network.target

[Service]
Type=simple
User=ec2-user
WorkingDirectory=/opt/time-api
ExecStart=/usr/bin/python3 -u /opt/time-api/server.py
Restart=always
Environment=EC2_INSTANCE_ID=$INSTANCE_ID
Environment=EC2_AZ=$AZ
Environment=PORT=8080
StandardOutput=append:/var/log/time-api/app.log
StandardError=append:/var/log/time-api/app.log

[Install]
WantedBy=multi-user.target
EOF

# Enable and start the service
systemctl enable time-api
systemctl start time-api

# Install and configure the CloudWatch agent to ship the app log to CloudWatch Logs
curl -sLo /tmp/amazon-cloudwatch-agent.rpm \
  https://amazoncloudwatch-agent.s3.amazonaws.com/amazon_linux/amd64/latest/amazon-cloudwatch-agent.rpm
rpm -U /tmp/amazon-cloudwatch-agent.rpm

cat > /opt/aws/amazon-cloudwatch-agent/etc/amazon-cloudwatch-agent.json << 'CWA_EOF'
{
  "logs": {
    "logs_collected": {
      "files": {
        "collect_list": [
          {
            "file_path": "/var/log/time-api/app.log",
            "log_group_name": "${log_group_name}",
            "log_stream_name": "{instance_id}",
            "timezone": "UTC"
          }
        ]
      }
    }
  }
}
CWA_EOF

/opt/aws/amazon-cloudwatch-agent/bin/amazon-cloudwatch-agent-ctl \
  -a fetch-config \
  -m ec2 \
  -c file:/opt/aws/amazon-cloudwatch-agent/etc/amazon-cloudwatch-agent.json \
  -s
