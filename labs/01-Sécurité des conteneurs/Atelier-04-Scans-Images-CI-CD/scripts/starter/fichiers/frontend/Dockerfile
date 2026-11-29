FROM nginxinc/nginx-unprivileged:1.27-alpine@<DIGEST_NGINX>

COPY nginx.conf /etc/nginx/conf.d/default.conf
COPY index.html /usr/share/nginx/html/index.html
COPY styles.css /usr/share/nginx/html/styles.css
COPY app.js /usr/share/nginx/html/app.js
USER 101:101
