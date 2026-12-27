# Para onde o greetd-switch volta (a digital no greeter, a senha digitada no
# greeter e o fim de uma sessão aberta numa instância): as sessões de $uid em
# $seat da classe user, locais, gráficas e ainda abertas, menos $except e a do
# VT $tty. Quem usa só age quando sai exatamente uma.
#
# Entrada: a lista do `loginctl list-sessions --json=short`, cada uma com
# state, remote e type do `loginctl show-session`.
.[]
| select(.uid == $uid and .class == "user" and .seat == $seat
    and .remote == "no" and (.state == "active" or .state == "online")
    and (.type == "wayland" or .type == "x11")
    and .session != $except and ($tty == "" or .tty != $tty))
| .session
